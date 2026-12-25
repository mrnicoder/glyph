import AppKit
import Carbon
import Core

/// Перехват клавиатуры: получает нажатие раньше приложения, спрашивает движок и печатает правку.
///
/// Живёт в собственном потоке с высоким приоритетом, чтобы ничто в программе не задерживало набор.
/// Нажатия никуда не передаются: движок держит в памяти последние слова, а этот класс только печатает.
public final class KeyboardTap {

    public enum Scope {
        /// Все программы пользователя.
        case session
        /// Одно тестовое окно.
        case process(pid_t)
        /// Без перехвата, для `rehearse`.
        case nowhere
    }

    /// Метка собственных событий. По ней программа узнаёт свои нажатия и не разбирает их повторно.
    /// В старшей половине числа — порядковый номер нажатия, чтобы заметить пропажу.
    public static let mark: Int64 = 0x544D_424C
    /// Служебное нажатие: само до программ не доходит, а только даёт напечатать правку внутри перехвата.
    private static let carrier: Int64 = 0x7FFF_FFFF << 32 | mark
    public static func isOwn(_ value: Int64) -> Bool { value & 0xFFFF_FFFF == mark }

    // Обращаться только из потока перехвата, через `perform`.
    public let engine: Engine
    /// Правило для программы, которой предназначены клавиши.
    public var modeFor: (pid_t) -> Mode = { _ in .full }
    public var hotKey = HotKey.option
    public var extraGestures = true
    /// Полная пауза: например, включена посторонняя раскладка.
    public var paused = false { didSet { if paused { engine.reset() } } }

    // Вызываются из потока перехвата.
    /// Нужно включить раскладку. Число — номер переключения, его надо вернуть в `confirm`.
    public var onSwitch: (Lang, Int) -> Void = { _, _ in }
    /// Горячая клавиша нажата, а набранного слова нет: значит, речь о выделенном тексте.
    public var onSelection: (Gesture) -> Void = { _ in }
    public var onEdit: (_ automatic: Bool) -> Void = { _ in }

    /// true — другая программа раз за разом съедает правки, false — правки снова доходят.
    public var onTrouble: (Bool) -> Void = { _ in }
    /// Правка дошла не целиком. Один раз на правку.
    public var onLost: () -> Void = {}
    /// macOS отключила перехват по таймауту: нажатия за это время прошли мимо.
    public var onTimeout: () -> Void = {}

    /// Отправленные правки, о которых ещё не известно, дошли ли они.
    private struct Delivery {
        var sent: [(number: Int64, isDelete: Bool)] = []
        var start = 0, epoch = 0        // с какого нажатия начинается исправленный текст
        var lostDeletes = 0, lostInserts = 0
        var fence: CGEventTimestamp?    // клавиша пользователя, которая идёт следом за правкой
        var attempts = 0
        var counted = false             // о пропаже уже сообщили
    }
    private var delivery = Delivery()
    private var number: Int64 = 0
    private var trouble = false

    private var loop: CFRunLoop!
    private var tap: CFMachPort?, mouse: CFMachPort?, tail: CFMachPort?
    private var sources: [CFRunLoopSource] = []
    private var idle: CFRunLoopTimer!, watch: CFRunLoopTimer!
    private var scope = Scope.session
    private let source = CGEventSource(stateID: .privateState)
    private var gestures = GestureRecognizer()
    private var target: pid_t = -1
    private var front: pid_t = -1           // программа впереди, по словам macOS
    private var clickedIn: pid_t = -1       // где щёлкнули после последнего нажатия
    private var onUserAction: ((Bool) -> Void)?
    private var userActed = false           // человек нажал клавишу или щёлкнул после `watchUser`
    /// Вставка, которая ждёт служебного нажатия. `spoiled` — человек успел раньше неё.
    private var pasting: (selecting: Int, spoiled: Bool, answer: (Bool) -> Void)?
    private var switches = 0
    private var overrideUntil: UInt64 = 0
    private var awaiting: UInt64 = 0        // до какого времени ждать, что нажатая смена языка состоится
    private var change: Lang?               // человек сменил язык, а движок об этом ещё не знает
    private var outbox: [CGEvent] = []      // только для тестового окна

    /// Сколько после переключения дописывать букву в событие самим: программы узнают о новой раскладке не сразу.
    private static let settle = Clock.ticks(0.4)
    /// Сколько ждать уведомления о раскладке после ⌘Space. Обычно оно приходит через 40–70 мс.
    private static let expectation = Clock.ticks(0.5)
    /// Сколько самое большее ждать, пока система переключит раскладку.
    private static let patience = Clock.ticks(5)
    /// После такого простоя набранное стирается из памяти. Подменяется в проверках.
    public var memory: CFTimeInterval = 30

    public init(engine: Engine) {
        self.engine = engine
        source?.localEventsSuppressionInterval = 0
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [unowned self] in
            Self.makeRealtime()
            loop = CFRunLoopGetCurrent()
            idle = CFRunLoopTimerCreateWithHandler(nil, .infinity, 1e9, 0, 0) { [weak self] _ in if self?.engine.strokes.isEmpty == false { self?.engine.reset() } }
            CFRunLoopAddTimer(loop, idle, .commonModes)
            watch = CFRunLoopTimerCreateWithHandler(nil, .infinity, 1e9, 0, 0) { [weak self] _ in self?.watched() }
            CFRunLoopAddTimer(loop, watch, .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "local.tumbler.keyboard"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    /// Приоритет реального времени, как у звука: занятый процессор не задерживает нажатия.
    /// Потоку нужно до 1 мс раз в 10 мс, и macOS сама понизит его, если он возьмёт больше.
    private static func makeRealtime() {
        var p = thread_time_constraint_policy_data_t(period: UInt32(Clock.ticks(0.010)), computation: UInt32(Clock.ticks(0.001)), constraint: UInt32(Clock.ticks(0.003)), preemptible: 1)
        let n = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &p) { q in
            q.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { thread_policy_set(pthread_mach_thread_np(pthread_self()), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, n) }
        }
    }

    /// Впереди теперь эта программа. Её правило узнано заранее: при первом нажатии не придётся спрашивать систему.
    public func prepare(_ pid: pid_t, _ mode: Mode) { keepWatch(); front = pid; if known.count > 200 { known = [:] }; known[pid] = mode }
    private var known: [pid_t: Mode] = [:]

    private static let sample = [5, 4, 11, 2, 17, 45].map { Stroke(code: $0, shift: false, caps: false, lang: .en) }
    /// Вхолостую проходит путь обычной правки, чтобы её код и данные не вытеснялись из памяти. Занимает микросекунды.
    public func stayWarm() {
        Self.sample.withUnsafeBufferPointer { _ = engine.detector.judge($0, current: .en, extra: 0); _ = engine.detector.judgeEarly($0, current: .en, extra: 0) }
    }

    /// Выполнить в потоке перехвата.
    public func perform(_ block: @escaping () -> Void) {
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, block)
        CFRunLoopWakeUp(loop)
    }

    /// Сообщать, что человек нажал клавишу или щёлкнул; true — он мог сам изменить буфер обмена: любое сочетание с ⌘ или ⌃, а Enter и щелчком выбирают «Копировать» в меню.
    /// nil — больше не сообщать, но для `paste` действия человека запоминаются и дальше. Вызывается из потока перехвата.
    public func watchUser(_ block: ((_ mayCopy: Bool) -> Void)?) {
        perform { [self] in
            onUserAction = block
            if block != nil { userActed = false; if !isWatching { glance() } }
        }
    }

    private func userDid(mayCopy: Bool) {
        userActed = true
        pasting?.spoiled = true
        onUserAction?(mayCopy)
    }

    /// Нажать ⌘V и `selecting` раз ⇧←, если после `watchUser` человек ничего не нажал и не щёлкнул. Решается внутри перехвата, на служебном нажатии: клавиша человека его не обгонит.
    /// `answer` вызывается из потока перехвата: true — напечатано, false — не будет. Служебное нажатие пропало — ответа нет до `withdrawPaste`.
    public func paste(selecting n: Int, answer: @escaping (Bool) -> Void) {
        perform { [self] in
            pasting?.answer(false)
            pasting = (n, userActed, answer)
            postCarrier()
        }
    }

    /// Больше не ждать: опоздавшее служебное нажатие ничего не вставит. Если вставка ещё не напечатана, её ответ — false.
    public func withdrawPaste() { perform { [self] in let p = pasting; pasting = nil; p?.answer(false) } }

    // MARK: Защита ввода

    /// Пока она включена, macOS прячет от перехвата все нажатия, и служебные тоже. Подменяется в проверках.
    public var secure: () -> Bool = { IsSecureEventInputEnabled() }

    /// Защита ввода включена — человек мог нажать что угодно: набранное забыть, буфер обмена считать его. Вызывать из потока перехвата.
    public func checkSecure() {
        guard secure() else { return }
        engine.reset(blind: true)
        // Править уже нечего, но новый язык движок знать должен.
        if let l = change { change = nil; engine.layoutChanged(to: l, byUser: true) }
        userDid(mayCopy: true)
    }

    /// Следит ли таймер за защитой ввода.
    public private(set) var isWatching = false
    private var watchUntil: CFAbsoluteTime = 0

    /// Перехват увидел действие человека: следить ещё `memory` секунд. Помнить может быть и нечего: защита скроет начало следующего слова.
    private func keepWatch() {
        watchUntil = CFAbsoluteTimeGetCurrent() + memory
        if !isWatching { glance() }         // срок уже заведённого таймера не сдвигать: при частых нажатиях он не сработал бы никогда
    }

    /// Посмотреть ещё раз через 50 мс: программы включают защиту и на 0,1 с.
    private func glance() { isWatching = true; CFRunLoopTimerSetNextFireDate(watch, CFAbsoluteTimeGetCurrent() + 0.05) }

    private func watched() {
        checkSecure()
        // Защита замечена, и слово уже помечено — дальше таймер не нужен. Пока правится выделенное, нужен всегда.
        if onUserAction != nil || (CFAbsoluteTimeGetCurrent() < watchUntil && !engine.expectsBlind) { glance() } else { isWatching = false }
    }

    // MARK: Включение и выключение

    public var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// Возвращает false, если macOS ещё не дала разрешение.
    public func start(_ scope: Scope = .session) -> Bool {
        stop(restarting: true)
        let done = DispatchSemaphore(value: 0)
        var ok = false
        perform { [self] in
            self.scope = scope
            let keys: [CGEventType] = [.keyDown, .flagsChanged], clicks: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            tap = create(keys, .defaultTap)
            if tap != nil {
                // Щелчки только наблюдаются: задержать или изменить их программа не может.
                mouse = create(clicks, .listenOnly)
                // Последний в цепочке: видит, что в итоге получит программа. Тоже только наблюдает.
                if case .session = scope { tail = create([.keyDown], .listenOnly, last: true) }
                delivery = Delivery()
                for t in [tap, mouse, tail].compactMap({ $0 }) {
                    guard let s = CFMachPortCreateRunLoopSource(nil, t, 0) else { continue }
                    CFRunLoopAddSource(loop, s, .commonModes); sources.append(s)
                }
                ok = true
            }
            done.signal()
        }
        done.wait()
        return ok
    }

    public func stop() { stop(restarting: false) }

    private func stop(restarting: Bool) {
        guard tap != nil else { return }
        let done = DispatchSemaphore(value: 0)
        perform { [self] in
            // Перехват ставят заново, потому что macOS его отключила. Своё уведомление об этом он уже не получит.
            if restarting, let tap, !CGEvent.tapIsEnabled(tap: tap) { onTimeout() }
            for t in [tap, mouse, tail].compactMap({ $0 }) { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
            for s in sources { CFRunLoopRemoveSource(loop, s, .commonModes) }
            sources = []; tap = nil; mouse = nil; tail = nil
            engine.reset()
            done.signal()
        }
        done.wait()
    }

    private func create(_ types: [CGEventType], _ options: CGEventTapOptions, last: Bool = false) -> CFMachPort? {
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        let watch: CGEventTapCallBack = { _, type, event, info in
            Unmanaged<KeyboardTap>.fromOpaque(info!).takeUnretainedValue().arrived(type, event)
            return Unmanaged.passUnretained(event)
        }
        let callback: CGEventTapCallBack = { proxy, type, event, info in
            let me = Unmanaged<KeyboardTap>.fromOpaque(info!).takeUnretainedValue()
            let replaced = me.handle(proxy, type, event)
            return me.flush(event, replaced) ? nil : Unmanaged.passUnretained(event)
        }
        let me = Unmanaged.passUnretained(self).toOpaque()
        switch scope {
        case .session: return CGEvent.tapCreate(tap: .cgSessionEventTap, place: last ? .tailAppendEventTap : .headInsertEventTap, options: options, eventsOfInterest: mask, callback: last ? watch : callback, userInfo: me)
        case .process(let pid): return CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: options, eventsOfInterest: mask, callback: callback, userInfo: me)
        case .nowhere: return nil
        }
    }

    // MARK: События

    /// Возвращает true, если вместо события уже отправлена его копия и само оно больше не нужно.
    private func handle(_ proxy: CGEventTapProxy, _ type: CGEventType, _ e: CGEvent) -> Bool {
        switch type {
        case .keyDown:
            let value = e.getIntegerValueField(.eventSourceUserData)
            if value == Self.carrier { retarget(e); applyChange(proxy); applyPaste(proxy); return true }
            if Self.isOwn(value) { return false }
            keepWatch()
            gestures.spoil()
            userDid(mayCopy: !e.flags.isDisjoint(with: [.maskCommand, .maskControl]) || [36, 76].contains(e.getIntegerValueField(.keyboardEventKeycode)))
            keyDown(proxy, e)
            if !delivery.sent.isEmpty { delivery.fence = e.timestamp }
        case .flagsChanged:
            if Self.isOwn(e.getIntegerValueField(.eventSourceUserData)) { return false }
            keepWatch()
            // 🌐 и Caps Lock тоже могут менять язык.
            if [57, 63].contains(e.getIntegerValueField(.keyboardEventKeycode)) { expectSwitch() }
            guard let g = gestures.flags(e.flags, code: e.getIntegerValueField(.keyboardEventKeycode), hotKey: hotKey, extra: extraGestures, now: mach_absolute_time()) else { return false }
            retarget(e)
            return gesture(g, proxy, e)
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            engine.reset()
            // Сюда же приходит отключение наблюдателя за щелчками: нажатия при нём не теряются.
            if type == .tapDisabledByTimeout, let tap, !CGEvent.tapIsEnabled(tap: tap) { onTimeout() }
            for t in [tap, mouse].compactMap({ $0 }) { CGEvent.tapEnable(tap: t, enable: true) }
        default:
            keepWatch()
            gestures.spoil()
            userDid(mayCopy: true)
            engine.reset(caution: Engine.midWordCaution)
            applyChange(proxy)
            clickedIn = front
        }
        return false
    }

    /// Клавиши пошли в другую программу: всё забыть и применить её правило.
    /// Если щелчок и привёл сюда, первое слово судим как обычно: сразу после перехода раскладка чаще всего и бывает неверной.
    /// Осторожность нужна, если щёлкнули уже здесь: курсор могли поставить посреди слова.
    private func retarget(_ e: CGEvent) {
        let pid = pid_t(e.getIntegerValueField(.eventTargetUnixProcessID))
        guard pid != target else { return }
        target = pid
        // После защиты ввода это первая клавиша: начало слова могли набрать уже здесь.
        engine.reset(caution: clickedIn == pid ? Engine.midWordCaution : 0, blind: engine.expectsBlind)
        engine.mode = known[pid] ?? modeFor(pid)
        known[pid] = engine.mode
    }

    /// Правила изменились: спросить заново при следующем нажатии.
    public func forgetTarget() { target = -1; known = [:] }

    /// Стрелки, Home, End, PgUp, PgDn и удаление вперёд: курсор мог оказаться посреди слова.
    private static let moves: Set<UInt8> = [123, 124, 125, 126, 115, 119, 116, 121, 117]

    private func keyDown(_ proxy: CGEventTapProxy, _ e: CGEvent) {
        retarget(e)
        applyChange(proxy)
        giveUp()
        clickedIn = -1
        if paused || engine.mode == .off { return }
        let flags = e.flags
        let code = UInt8(truncatingIfNeeded: e.getIntegerValueField(.keyboardEventKeycode) & 127)
        // С ⌃ стрелки переключают рабочие столы, это обычное сочетание.
        if Self.moves.contains(code), !flags.contains(.maskControl) { engine.reset(caution: Engine.midWordCaution); return }
        // ⌘Space, ⌃Space, ⌃⌥Space меняют язык, а текст не трогают.
        if code == 49, !flags.isDisjoint(with: [.maskCommand, .maskControl]) { expectSwitch(); return }
        // Прочие сочетания клавиш могут сделать с текстом что угодно.
        guard flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate]) else { engine.reset(); return }
        CFRunLoopTimerSetNextFireDate(idle, CFAbsoluteTimeGetCurrent() + memory)

        let before = engine.lang
        switch code {
        case 51: engine.backspace()
        case 49: act(engine.boundary(.space), proxy)
        case 48: act(engine.boundary(.tab), proxy); engine.reset()
        case 36, 76: act(engine.boundary(.enter), proxy); engine.reset()
        default:
            let shift = flags.contains(.maskShift), caps = flags.contains(.maskAlphaShift)
            // Esc, F-клавиши: текст мог измениться.
            guard engine.char(code, shift: shift, caps: caps) != 0 else { engine.reset(); return }
            if e.getIntegerValueField(.keyboardEventAutorepeat) != 0, engine.detector.isLetterKey(Stroke(code: code, shift: shift, caps: caps, lang: before)) {
                // Удержанная буква: вместо повторов программа может показать меню акцентов. Сколько букв на экране, неизвестно.
                engine.reset(caution: Engine.midWordCaution, blind: engine.inBlindWord)
            } else {
                act(engine.key(code, shift: shift, caps: caps), proxy)
                if engine.lang != before { switched() }
            }
            if mach_absolute_time() < overrideUntil {
                var c = engine.char(code, shift: shift, caps: caps)
                e.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
            }
            return
        }
        if engine.lang != before { switched() }
    }

    /// Правка печатается прямо в перехвате: следующая клавиша не может её обогнать.
    /// Возвращает true, если отпускание модификатора уже отправлено копией.
    private func gesture(_ g: Gesture, _ proxy: CGEventTapProxy, _ e: CGEvent) -> Bool {
        if paused || engine.mode == .off { return false }
        applyChange(proxy)
        let before = engine.lang
        guard g == .convert, let release = e.copy(), case let a = engine.manual(), a != .none else {
            // Выделенным текстом займёмся, когда программа увидит, что модификатор отпущен.
            perform { [self] in onSelection(g) }
            return false
        }
        CFRunLoopTimerSetNextFireDate(idle, CFAbsoluteTimeGetCurrent() + memory)
        // Сначала программа увидит, что модификатор отпущен, и только потом правку.
        release.setIntegerValueField(.eventSourceUserData, value: Self.mark)
        post(release, proxy)
        act(a, proxy)
        if engine.lang != before { switched() }
        return true
    }

    // MARK: Раскладка

    private func switched() {
        switches += 1
        // Пока система не подтвердит новую раскладку, буквы пишем сами. Под нагрузкой она может запоздать.
        overrideUntil = mach_absolute_time() + Self.patience
        onSwitch(engine.lang, switches)
    }

    /// Система переключила раскладку по нашей просьбе.
    public func confirm(_ l: Lang, _ number: Int) {
        guard number == switches else { return }
        overrideUntil = mach_absolute_time() + Self.settle
        engine.layoutChanged(to: l, byUser: false)
    }

    /// Раскладка не переключилась: движок и дальше судит по настоящей. nil — включена посторонняя.
    public func refuse(_ number: Int, actual: Lang?) {
        guard number == switches else { return }
        overrideUntil = 0
        if let actual { engine.layoutChanged(to: actual, byUser: false) }
    }

    /// Раскладку сменил пользователь или другая программа.
    public func layoutChanged(to l: Lang, byUser: Bool) {
        giveUp()
        overrideUntil = byUser ? mach_absolute_time() + Self.settle : 0
        guard byUser, l != engine.lang, !engine.strokes.isEmpty else { change = nil; engine.layoutChanged(to: l, byUser: byUser); return }
        // Может понадобиться правка, а печатать её можно только внутри перехвата: иначе клавиша, нажатая прямо сейчас, её обгонит.
        change = l
        postCarrier()
    }

    /// Код 68 не назначен ни одной клавише и ничего не печатает. Код 127 не годится: в окне livetest такое нажатие до перехвата не доходит.
    private func postCarrier() {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: 68, keyDown: true) else { return }
        e.flags = []
        e.setIntegerValueField(.eventSourceUserData, value: Self.carrier)
        post(e, nil)
    }

    /// Сообщает движку о смене языка — на служебном нажатии или на клавише человека, смотря что пришло раньше.
    private func applyChange(_ proxy: CGEventTapProxy) {
        guard let l = change else { return }
        change = nil
        act(engine.layoutChanged(to: l, byUser: true), proxy)
        if engine.lang != l { switched() }
    }

    /// Только на служебном нажатии: на клавише человека вставка опоздала бы.
    private func applyPaste(_ proxy: CGEventTapProxy) {
        guard let p = pasting else { return }
        pasting = nil
        if !p.spoiled {
            press(9, nil, .maskCommand, proxy)
            // Снова выделить вставленное: тогда повторное нажатие вернёт как было.
            for _ in 0..<p.selecting { press(123, nil, .maskShift, proxy) }
        }
        p.answer(!p.spoiled)
    }

    /// Уведомления о раскладке нет слишком долго: языка не сменили.
    private func giveUp() {
        guard awaiting != 0, mach_absolute_time() >= awaiting else { return }
        awaiting = 0
        engine.didNotSwitch()
    }

    /// Нажато то, чем меняют язык. Пока неизвестно, сменился ли он, буквы пишем сами: экран и память не разойдутся.
    private func expectSwitch() {
        if paused || engine.mode == .off { return }
        engine.willSwitch()
        awaiting = mach_absolute_time() + Self.expectation
        overrideUntil = max(overrideUntil, awaiting)
    }

    // MARK: Печать

    private func act(_ a: Engine.Action, _ proxy: CGEventTapProxy) {
        switch a {
        case .none: return
        case .edit(let ed):
            if delivery.epoch != engine.epoch || (delivery.sent.isEmpty && delivery.lostDeletes == 0 && delivery.lostInserts == 0) {
                delivery = Delivery(start: ed.insert.lowerBound, epoch: engine.epoch)
            } else { delivery.start = min(delivery.start, ed.insert.lowerBound) }
            tracking = true; defer { tracking = false }
            for _ in 0..<ed.delete { press(51, nil, [], proxy) }
            for s in engine.strokes[ed.insert] {
                press(CGKeyCode(s.code), [engine.detector.layouts.char(s, s.lang)], s.shift ? .maskShift : [], proxy)
            }
            onEdit(ed.automatic)
        case .expand(let n, let text):
            for _ in 0..<n { press(51, nil, [], proxy) }
            for c in text {
                // С ⇧: на простой Enter мессенджер отправил бы сообщение с одной первой строкой.
                if c.isNewline { press(36, nil, .maskShift, proxy) } else { press(0, Array(String(c).utf16), [], proxy) }
            }
            onEdit(true)
        }
    }

    /// Одно нажатие. Буква записана в само событие, поэтому не зависит от того, какая раскладка включена сейчас.
    private func press(_ code: CGKeyCode, _ text: [UniChar]?, _ flags: CGEventFlags, _ proxy: CGEventTapProxy?) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            if tracking, down, case .session = scope {
                number = number % 0x3FFF_FFFF + 1
                delivery.sent.append((number, code == 51))
                e.setIntegerValueField(.eventSourceUserData, value: number << 32 | Self.mark)
            } else { e.setIntegerValueField(.eventSourceUserData, value: Self.mark) }
            if let text { e.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
            post(e, proxy)
        }
    }

    /// Внутри перехвата событие встаёт в очередь строго перед текущей клавишей.
    private func post(_ e: CGEvent, _ proxy: CGEventTapProxy?) {
        switch scope {
        case .session: if let proxy { e.tapPostEvent(proxy) } else { e.post(tap: .cgSessionEventTap) }
        case .process(let pid): if proxy != nil { outbox.append(e) } else { e.postToPid(pid) }
        case .nowhere: outbox.append(e)
        }
    }

    /// Проверка без окна и разрешений: событие проходит обычный путь, а всё отправленное возвращается списком и никуда не уходит.
    /// `passed` — дойдёт ли до программы само событие.
    public func rehearse(_ type: CGEventType, _ e: CGEvent) -> (sent: [CGEvent], passed: Bool) {
        scope = .nowhere
        let replaced = handle(OpaquePointer(bitPattern: 1)!, type, e)
        return (takeSent(), !replaced)
    }
    /// Что отправлено после прошлого вызова, для проверки.
    public func takeSent() -> [CGEvent] { defer { outbox = [] }; return outbox }

    // MARK: Дошла ли правка

    private var tracking = false        // сейчас печатается правка, которую надо проверить

    /// Конец цепочки. События идут строго по порядку: если следующая клавиша уже здесь, а части правки нет, её кто-то съел.
    private func arrived(_ type: CGEventType, _ e: CGEvent) {
        guard type == .keyDown else {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { delivery = Delivery(); if let tail { CGEvent.tapEnable(tap: tail, enable: true) } }
            return
        }
        let value = e.getIntegerValueField(.eventSourceUserData)
        if Self.isOwn(value) {
            let n = value >> 32
            guard n != 0, let i = delivery.sent.firstIndex(where: { $0.number == n }) else { return }
            for s in delivery.sent[..<i] { lose(s.isDelete) }
            delivery.sent.removeSubrange(...i)
            return
        }
        let damaged = delivery.lostDeletes > 0 || delivery.lostInserts > 0
        if delivery.fence == e.timestamp {
            for s in delivery.sent { lose(s.isDelete) }
            delivery.sent = []; delivery.fence = nil
        } else if !damaged || !delivery.sent.isEmpty { return }      // правка ещё в пути
        if delivery.lostDeletes == 0, delivery.lostInserts == 0 {
            delivery.attempts = 0
            if trouble { trouble = false; onTrouble(false) }
            return
        }
        if !delivery.counted { delivery.counted = true; onLost() }
        // Две попытки сразу, дальше — только на пробелах: незачем бороться с помехой на каждой букве.
        if delivery.attempts < 2 || e.getIntegerValueField(.keyboardEventKeycode) == 49 { perform { [self] in finishWord() } }
        if delivery.attempts >= 2, !trouble { trouble = true; onTrouble(true) }
    }

    private func lose(_ isDelete: Bool) { if isDelete { delivery.lostDeletes += 1 } else { delivery.lostInserts += 1 } }

    /// Правка дошла не целиком, например «ghbвет». Стирает всё с её начала и печатает заново.
    private func finishWord() {
        let d = delivery, end = engine.strokes.count
        guard d.epoch == engine.epoch, d.start < end, !paused, engine.mode != .off else { delivery = Delivery(); return }
        guard d.sent.isEmpty else { return }
        let onScreen = max(0, end - d.start + d.lostDeletes - d.lostInserts)
        delivery.lostDeletes = 0; delivery.lostInserts = 0; delivery.attempts += 1
        tracking = true; defer { tracking = false }
        for _ in 0..<onScreen { press(51, nil, [], nil) }
        for s in engine.strokes[d.start..<end] { press(CGKeyCode(s.code), [engine.detector.layouts.char(s, s.lang)], s.shift ? .maskShift : [], nil) }
    }

    /// Правка в тестовом окне: каждое событие адресуется явно, чтобы ни одно не ушло в чужую программу.
    /// Текущая клавиша отправляется следом, если её копия ещё не отправлена. Возвращает true, если исходное событие нужно погасить.
    private func flush(_ current: CGEvent, _ replaced: Bool) -> Bool {
        guard case .process(let pid) = scope, !outbox.isEmpty else { return replaced }
        for e in outbox { e.postToPid(pid) }
        outbox = []
        if replaced { return true }
        current.setIntegerValueField(.eventSourceUserData, value: Self.mark)
        current.copy()?.postToPid(pid)
        return true
    }

    /// Сочетание клавиш для работы с выделенным текстом: ⌘C.
    public func shortcut(_ code: CGKeyCode, _ flags: CGEventFlags) { press(code, nil, flags, nil) }
}

/// Время в единицах `mach_absolute_time`.
public enum Clock {
    private static let base: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()
    public static func ticks(_ seconds: Double) -> UInt64 { UInt64(seconds * 1e9 * Double(base.denom) / Double(base.numer)) }
}
