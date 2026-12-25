// То, что проверяется без окна и без разрешений: жесты, состояния, автозамены.
import AppKit
import Carbon
import CoreGraphics
import Core
import Foundation
import Input

var failures = 0
func expect(_ what: String, _ got: String, _ want: String) {
    if got != want { failures += 1 }
    print("\(got == want ? "✓" : "✗") \(what): \(got == want ? got.debugDescription : "получено \(got.debugDescription), ожидалось \(want.debugDescription)")")
    // Поле пароля в любой программе прячет буквы и от нашего перехвата: провал тогда говорит не о коде.
    if got != want, IsSecureEventInputEnabled() { print("  сейчас включена защита ввода, повторите без неё") }
}
func finish() -> Never {
    print(failures == 0 ? "✓ готово" : "✗ провалено: \(failures)")
    exit(failures == 0 ? 0 : 1)
}

func units() { gestures(); states(); badges(); abbreviations(); switching(); languageKeys(); selectionKeys(); hiddenKeys(); hiddenSweep(); hiddenSelection() }

private func gestures() {
    /// Шаг: через сколько секунд после предыдущего, код клавиши, что теперь зажато. Код nil — обычная клавиша или щелчок.
    typealias Step = (after: Double, code: Int64?, held: CGEventFlags)
    func run(_ key: HotKey, extra: Bool = true, _ steps: [Step]) -> String {
        var r = GestureRecognizer(), t = 1000.0, out: [String] = []
        for s in steps {
            t += s.after
            guard let c = s.code else { r.spoil(); continue }
            if let g = r.flags(s.held, code: c, hotKey: key, extra: extra, now: Clock.ticks(t)) { out.append("\(g)") }
        }
        return out.joined(separator: " ")
    }
    let alt = CGEventFlags.maskAlternate, shift = CGEventFlags.maskShift, ctrl = CGEventFlags.maskControl, cmd = CGEventFlags.maskCommand
    let option: [Step] = [(0, 58, alt), (0.1, 58, [])], rightOption: [Step] = [(0, 61, alt), (0.1, 61, [])]
    let withShift: [Step] = [(0, 58, alt), (0.05, 56, [alt, shift]), (0.05, 56, alt), (0.05, 58, [])]
    let withCtrl: [Step] = [(0, 58, alt), (0.05, 59, [alt, ctrl]), (0.05, 58, ctrl), (0.05, 59, [])]
    let tapShift: [Step] = [(0, 56, shift), (0.05, 56, [])]
    expect("короткое ⌥", run(.option, option), "convert")
    expect("⌥ дважды — два жеста", run(.option, option + [(0.2, 58, alt), (0.1, 58, [])]), "convert convert")
    expect("⌥ с клавишей — не жест", run(.option, [(0, 58, alt), (0.05, nil, alt), (0.05, 58, [])]), "")
    expect("и следующее короткое ⌥ работает", run(.option, [(0, 58, alt), (0.05, nil, alt), (0.05, 58, [])] + option), "convert")
    expect("⌥ 0,44 с — ещё жест", run(.option, [(0, 58, alt), (0.44, 58, [])]), "convert")
    expect("⌥ 0,46 с — уже нет", run(.option, [(0, 58, alt), (0.46, 58, [])]), "")
    expect("⌥⇧", run(.option, withShift), "changeCase")
    expect("⌥⌃", run(.option, withCtrl), "transliterate")
    expect("⌥⇧ выключено", run(.option, extra: false, withShift), "")
    expect("⌥⌃ выключено", run(.option, extra: false, withCtrl), "")
    expect("⌥⌘ — не жест", run(.option, [(0, 58, alt), (0.05, 55, [alt, cmd]), (0.05, 55, alt), (0.05, 58, [])]), "")
    expect("двойной ⇧", run(.doubleShift, tapShift + [(0.2, 56, shift), (0.05, 56, [])]), "convert")
    expect("тройной ⇧ — один жест", run(.doubleShift, tapShift + [(0.1, 56, shift), (0.05, 56, []), (0.1, 56, shift), (0.05, 56, [])]), "convert")
    expect("один ⇧", run(.doubleShift, tapShift), "")
    expect("два ⇧ с долгой паузой", run(.doubleShift, tapShift + [(0.6, 56, shift), (0.05, 56, [])]), "")
    expect("между ⇧ была буква", run(.doubleShift, tapShift + [(0.05, nil, []), (0.05, 56, shift), (0.05, 56, [])]), "")
    expect("правый ⌥", run(.rightOption, rightOption), "convert")
    expect("левый ⌥ вместо правого", run(.rightOption, option), "")
    expect("правый ⌘", run(.rightCommand, [(0, 54, cmd), (0.1, 54, [])]), "convert")
    expect("левый ⌘ вместо правого", run(.rightCommand, [(0, 55, cmd), (0.1, 55, [])]), "")
    expect("клавиша не выбрана", run(.none, option), "")
    expect("⌘Space правым ⌘ — не жест", run(.rightCommand, [(0, 54, cmd), (0.05, nil, cmd), (0.05, 54, [])]), "")
    expect("⌃Space — не жест", run(.control, [(0, 59, ctrl), (0.05, nil, ctrl), (0.05, 59, [])]), "")
    expect("🌐 и Caps Lock — не жесты", run(.option, [(0, 63, .maskSecondaryFn), (0.05, 63, []), (0.05, 57, .maskAlphaShift), (0.05, 57, [])]), "")
}

private func states() {
    func state(_ change: (inout Facts) -> Void = { _ in }) -> String {
        var f = Facts(hasModel: true, rival: false, hasLayouts: true, trusted: true, language: .ru, autoSwitch: true, layoutStuck: false, secureSeconds: nil, secureApp: nil)
        change(&f)
        return "\(AppState(f))"
    }
    expect("всё в порядке", state(), "working")
    expect("только по клавише", state { $0.autoSwitch = false }, "autoOff")
    expect("защита ввода 2,9 с", state { $0.secureSeconds = 2.9 }, "working")
    expect("защита ввода 3 с", state { $0.secureSeconds = 3 }, "secureInput(by: nil)")
    expect("известно, кто её включил", state { $0.secureSeconds = 9; $0.secureApp = "Safari" }, "secureInput(by: Optional(\"Safari\"))")
    expect("нет разрешения важнее защиты ввода", state { $0.secureSeconds = 9; $0.trusted = false }, "needsPermission")
    expect("раскладка не переключилась", state { $0.layoutStuck = true }, "layoutStuck")
    expect("посторонняя раскладка", state { $0.language = nil }, "foreignLayout")
    expect("открыт Punto", state { $0.rival = true }, "rivalRunning")
    expect("нет словаря", state { $0.hasModel = false; $0.rival = true }, "broken")
    expect("при защите ввода перехват остаётся", "\(AppState.secureInput(by: nil).isReady)", "true")
}

private func badges() {
    let work = Badge(.working, .ru), secure = Badge(.secureInput(by: nil), .ru)
    expect("обычный значок", "\(work.label) \(work.filled)", "РУ true")
    expect("при защите ввода — контурный", "\(secure.label) \(secure.filled)", "РУ false")
    expect("VoiceOver сообщает о защите ввода", secure.voice, "Glyph, раскладка русская, отдыхает: включена защита ввода (поле пароля)")
    expect("с именем программы", Badge(.secureInput(by: "Safari"), .en).voice, "Glyph, раскладка английская, отдыхает: включена защита ввода (поле пароля), программа «Safari»")
    expect("VoiceOver называет язык", work.voice, "Glyph, раскладка русская, исправляет раскладку сам")
    let a = Badge(.needsPermission, .en), b = Badge(.rivalRunning, .en)
    expect("при том же «!» новая причина — новый значок", "\(a.label == b.label) \(a == b)", "true false")
}

private func abbreviations() {
    func show(_ rows: [(String, String)]) -> String {
        Abbreviations.problems(rows).map { $0.map { "\($0)" } ?? "ok" }.joined(separator: ",") + " " + Abbreviations.table(rows).map { "\($0)=\($1)" }.sorted().joined(separator: ",")
    }
    expect("обычные сокращения", show([("мск", "Москва"), (" спб ", "Петербург")]), "ok,ok мск=Москва,спб=Петербург")
    expect("пробел внутри", show([("с ув", "С уважением")]), "space ")
    expect("повтор: работает нижнее", show([("мск", "Москва"), ("мск", "Московский")]), "repeated,ok мск=Московский")
    expect("недописанная строка — не повтор", show([("мск", "Москва"), ("мск", ""), ("", "")]), "ok,ok,ok мск=Москва")
}

/// Раскладку включает подставная система со своими часами: настоящая не затронута.
private func switching() {
    final class Fake {
        var time = 0.0, id = "en", refuses = false, asked: [String] = [], log: [String] = []
        /// Через сколько секунд видна каждая следующая просьба; nil — никогда.
        var delays: [Double?] = []
        private var plan: [(at: Double, run: () -> Void)] = []
        lazy var requests: LayoutRequests = {
            let r = LayoutRequests(.init(current: { self.id }, select: { self.select($0) }, now: { self.time }, after: { self.after($0, $1) }))
            r.onSettled = { self.log.append("сверка:\(self.id)") }
            return r
        }()
        private func select(_ new: String) -> Bool {
            asked.append(new)
            if refuses { return false }
            if let d = delays.removeFirst() { if d == 0 { id = new } else { after(d) { self.id = new; self.notice() } } }
            return true
        }
        func notice() { log.append(requests.explains(id) ? "своя:\(id)" : "человек:\(id)") }
        func after(_ s: Double, _ run: @escaping () -> Void) { plan.append((time + s, run)) }
        func ask(_ id: String) { requests.request(id) { self.log.append("\(id) \($0 ? "да" : "нет") \(Int((self.time * 1000).rounded()))") } }
        func run(_ s: Double) {
            let end = time + s
            while let i = plan.indices.min(by: { plan[$0].at < plan[$1].at }), plan[i].at <= end { let p = plan.remove(at: i); time = p.at; p.run() }
            time = end
        }
        var story: String { log.joined(separator: ", ") }
    }
    func story(_ delays: [Double?], _ steps: (Fake) -> Void) -> String { let f = Fake(); f.delays = delays; steps(f); f.run(2); return f.story }

    expect("раскладка видна сразу", story([0]) { $0.ask("ru") }, "ru да 0")
    let soon = story([0.03]) { $0.ask("ru") }
    expect("видна через 30 мс — ждём, а не отказ", "\(soon.hasPrefix("своя:ru, ru да ")) \(soon.contains("нет"))", "true false")
    expect("не видна никогда — отказ через 0,5 с", story([nil]) { $0.ask("ru") }, "ru нет 500")
    let refused = Fake(); refused.refuses = true; refused.ask("ru"); refused.run(2)
    expect("macOS вернула ошибку — отказ сразу", refused.story, "ru нет 0")
    // Правка и тут же отмена. По словам macOS раскладка всё ещё английская, но просить её надо: русская уже в пути.
    let back = Fake(); back.delays = [0.03, 0.04]; back.ask("ru"); back.run(0.005); back.ask("en"); back.run(2)
    expect("вторая просьба доходит до macOS", back.asked.joined(separator: " "), "ru en")
    expect("первая просьба забыта, её след не принят за человека", back.story, "en да 5, своя:ru, своя:en, сверка:en")
    // Третья раскладка — точно человек: наше ожидание прекращается молча.
    expect("человек выбрал другую, пока ждали", story([nil]) { f in f.ask("ru"); f.run(0.1); f.id = "de"; f.notice() }, "человек:de")
    // Наша раскладка уже видна, просьб больше нет: дальше любое переключение — человек.
    expect("человек вернул прежнюю сразу после нас", story([0]) { f in f.ask("ru"); f.run(0.05); f.id = "en"; f.notice() }, "ru да 0, человек:en")
    expect("вторая просьба не выполнена — отказ один раз", story([0.03, nil]) { f in f.ask("ru"); f.run(0.005); f.ask("lv") }.components(separatedBy: "нет").count.description, "2")
}

/// Настоящий путь события через `KeyboardTap`. Ни одно нажатие никуда не отправляется.
private final class Desk {
    static let model: LanguageModel = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let m = LanguageModel(url: root.appendingPathComponent("Resources/model.bin")) else { fatalError("нет модели") }
        return m
    }()
    static let pair: LayoutPair = {
        guard let en = SystemLayouts.installed(id: "com.apple.keylayout.ABC", lang: .en), let ru = SystemLayouts.installed(id: "com.apple.keylayout.RussianWin", lang: .ru) else { fatalError("нет раскладок") }
        return LayoutPair(en: en, ru: ru)
    }()
    let tap: KeyboardTap, keys = [Lang.en: Desk.pair.en.strokes(lang: .en), .ru: Desk.pair.ru.strokes(lang: .ru)]
    var screen: [UInt16] = [], system: Lang       // раскладка по мнению программы: буква, которую она поставит сама
    var asked: [Lang] = [], carriers: [CGEvent] = []
    /// Включена ли защита ввода. Настоящая на проверку не влияет.
    final class Flag { var on = false }
    let secure = Flag()
    init(_ l: Lang) {
        system = l
        tap = KeyboardTap(engine: Engine(detector: Detector(model: Desk.model, layouts: Desk.pair), lang: l))
        tap.secure = { [secure] in secure.on }
        tap.onSwitch = { [unowned self] l, n in asked.append(l); system = l; tap.confirm(l, n) }
    }
    /// Выполнить в потоке перехвата и дождаться: там же работает его таймер.
    @discardableResult func inTap<T>(_ block: @escaping () -> T) -> T {
        var result: T!
        let done = DispatchSemaphore(value: 0)
        tap.perform { result = block(); done.signal() }
        done.wait()
        return result
    }
    func feed(_ type: CGEventType, _ e: CGEvent) {
        let r = inTap { [tap] in tap.rehearse(type, e) }
        for x in r.sent + (r.passed && type == .keyDown ? [e] : []) where x.type == .keyDown { show(x) }
    }
    private func show(_ e: CGEvent) {
        if !e.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate]) { return }
        if e.getIntegerValueField(.keyboardEventKeycode) == 51 { if !screen.isEmpty { screen.removeLast() }; return }
        var n = 0, u = [UniChar](repeating: 0, count: 8)
        e.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &n, unicodeString: &u)
        screen += u.prefix(n)
    }
    func press(_ code: UInt8, shift: Bool = false, _ held: CGEventFlags = [], again: Bool = false) {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)!
        e.flags = shift ? held.union(.maskShift) : held
        if again { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        var c = code == 49 ? 32 : Desk.pair[system].char(code, shift: shift, caps: false)
        e.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
        feed(.keyDown, e)
    }
    /// Клавиши, которыми этот текст набирают в раскладке `l`, какая бы ни была включена.
    func type(_ s: String, _ l: Lang) { for c in s.utf16 { if c == 32 { press(49) } else { let k = keys[l]![c]!; press(k.code, shift: k.shift) } } }
    func modifier(_ code: Int64, _ f: CGEventFlags) {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)!
        e.type = .flagsChanged; e.flags = f; feed(.flagsChanged, e)
    }
    /// Уведомление о новой раскладке. Служебное нажатие, если оно понадобилось, вернётся в `carry`.
    func notice(_ l: Lang) { system = l; carriers += inTap { [tap] in tap.layoutChanged(to: l, byUser: true); return tap.takeSent() } }
    func carry() { let c = carriers; carriers = []; for e in c { feed(.keyDown, e) } }
    /// Набрано при включённой защите ввода: на экране есть, а перехват этого не видел. ⌫ — «<».
    /// `timer` — ждать настоящего таймера, иначе проверка вызывается сразу.
    func hidden(_ s: String, _ l: Lang, timer: Bool = true) {
        secure.on = true
        for c in s.utf16 {
            if c == 60 { screen.removeLast() } else if c == 32 { screen.append(32) } else { let k = keys[l]![c]!; screen.append(Desk.pair[system].char(k.code, shift: k.shift, caps: false)) }
        }
        if timer { usleep(80_000) } else { inTap { [tap] in tap.checkSecure() } }
        secure.on = false
        inTap {}
    }
    var story: String { "\(String(utf16CodeUnits: screen, count: screen.count))|\(tap.engine.lang)" }
}

/// Смена языка с клавиатуры.
private func languageKeys() {
    func desk(_ l: Lang, _ steps: (Desk) -> Void) -> String { let d = Desk(l); steps(d); return d.story }
    let kept: [(String, CGEventFlags, Int)] = [("⌘Space", .maskCommand, 3), ("⌃Space", .maskControl, 3), ("⌃⌥Space", [.maskControl, .maskAlternate], 3), ("⌥Space", .maskAlternate, 0), ("⇧⌥Space", [.maskShift, .maskAlternate], 0)]
    for (name, f, n) in kept { let d = Desk(.ru); d.type("дом", .ru); d.press(49, f); expect("\(name): в памяти осталось", "\(d.tap.engine.strokes.count)", "\(n)") }
    do { let d = Desk(.ru); d.type("дом", .ru); d.press(8, .maskCommand); expect("⌘C: память стёрта", "\(d.tap.engine.strokes.count)", "0") }

    // Человек нажал смену языка и печатает, не дожидаясь уведомления.
    let ways: [(String, (Desk) -> Void)] = [("⌘Space", { $0.press(49, .maskCommand) }), ("⌃Space", { $0.press(49, .maskControl) }),
                                            ("🌐", { $0.modifier(63, .maskSecondaryFn); $0.modifier(63, []) }), ("Caps Lock", { $0.modifier(57, []) })]
    for (name, go) in ways {
        for late in 0...2 {
            expect("\(name) посреди слова, опоздание \(late)", desk(.ru) { d in
                d.type("поставил ", .ru); d.type("gi", .en); go(d); d.type(String("thub ".prefix(late)), .en); d.notice(.en); d.carry(); d.type(String("thub ".dropFirst(late)), .en)
            }, "поставил github |en")
        }
    }
    for late in 0...3 {
        expect("верное слово, ⌘Space, запятая, опоздание \(late)", desk(.ru) { d in
            d.type("это не", .ru); d.press(49, .maskCommand); d.type(String(", because ".prefix(late)), .en); d.notice(.en); d.carry(); d.type(String(", because ".dropFirst(late)), .en)
        }, "это не, because |en")
    }
    expect("macOS переключила раскладку раньше уведомления", desk(.ru) { d in
        d.type("gi", .en); d.press(49, .maskCommand); d.system = .en; d.type("t", .en); d.notice(.en); d.carry(); d.type("hub ", .en)
    }, "github |en")
    expect("клавиша обогнала служебное нажатие", desk(.ru) { d in
        d.type("поставил ", .ru); d.press(49, .maskCommand); d.type("n", .en); d.notice(.en); d.type("o", .en); d.carry(); d.type(" ", .en)
    }, "поставил no |en")
    expect("служебное нажатие до программы не доходит", desk(.ru) { d in d.type("дом", .ru); d.press(49, .maskCommand); d.notice(.en); d.carry() }, "дом|en")
    do {
        // Между уведомлением и служебным нажатием человек перешёл в другую программу.
        let d = Desk(.ru); d.type("gi", .en); d.press(49, .maskCommand); d.type("t", .en); d.notice(.en)
        let shown = d.screen, n = d.carriers.count
        for e in d.carriers { e.setIntegerValueField(.eventTargetUnixProcessID, value: 4242) }
        d.carry()
        expect("служебное нажатие попало в чужое окно: правки нет, память стёрта", "\(n) \(d.screen == shown) \(d.tap.engine.strokes.count) \(d.tap.engine.lang)", "1 true 0 en")
    }
    expect("уведомления нет — ничего не меняется", desk(.ru) { d in d.type("до", .ru); d.press(49, .maskCommand); d.type("м ", .ru) }, "дом |ru")
    expect("второе нажатие языка не сменило — слово решается как обычно", desk(.ru) { d in
        d.type("gi", .en); d.press(49, .maskCommand); d.notice(.en); d.carry(); d.modifier(57, []); usleep(550_000); d.type("thub ", .en)
    }, "github |en")
    expect("уведомление позже 0,5 с — набранное не трогать", desk(.ru) { d in
        d.type("дом ", .ru); d.press(49, .maskCommand); d.type("он ", .ru); usleep(550_000); d.notice(.en); d.carry()
    }, "дом он |en")
    do {
        let d = Desk(.en); d.type("github", .en); d.type(" ", .en)
        d.type("ghbdt", .en); d.press(49, .maskCommand); d.notice(.en); d.carry(); d.type("n ", .en)
        expect("по привычке после правки: слово цело, раскладку просим вернуть", "\(d.story) \(d.asked.map { "\($0)" }.joined(separator: ","))", "github привет |ru ru,ru")
    }

    // Удержанная клавиша.
    do {
        let d = Desk(.en); d.type("ghb", .en); d.press(11, again: true)
        expect("автоповтор буквы: набранное забыто", "\(d.tap.engine.strokes.count)", "0")
        d.press(11, again: true); let shown = d.story
        d.press(27); d.press(27, again: true); expect("автоповтор знака считается", "\(d.tap.engine.strokes.count)", "2")
        expect("автоповтор буквы проходит в программу", shown, "ghbbb|en")
        d.type("дом", .ru); let n = d.tap.engine.strokes.count
        d.press(51); d.press(51, again: true); expect("автоповтор ⌫ стирает", "\(n - d.tap.engine.strokes.count)", "2")
    }
}

/// Выделенный текст: что человек успел сделать, пока программа отвечала на ⌘C.
private func selectionKeys() {
    /// Дождаться, пока поток перехвата выполнит всё, о чём его просили.
    func settle(_ d: Desk) { d.inTap {} }
    /// Короткое ⌥. Заодно первый `rehearse` отключает настоящую отправку.
    func asked(_ l: Lang = .en) -> Desk { let d = Desk(l); d.modifier(58, .maskAlternate); d.modifier(58, []); settle(d); return d }

    for (what, code, held, want) in [("⌘C", 8, .maskCommand, true), ("⌘⇧C", 8, [.maskCommand, .maskShift], true), ("⌃C", 8, .maskControl, true), ("Return", 36, [], true), ("Enter", 76, [], true),
                                     ("буква", 8, [], false), ("⇧ с буквой", 8, .maskShift, false), ("стрелка", 124, [], false)] as [(String, UInt8, CGEventFlags, Bool)] {
        let d = asked(); var got: [Bool] = []
        d.tap.watchUser { got.append($0) }; settle(d)
        d.press(code, held)
        expect("\(what): мог скопировать сам", "\(got)", "[\(want)]")
    }

    /// Просьба вставить и то, что произошло до и после служебного нажатия. Итог: что отправлено на каждом шаге и ответ перехвата.
    func story(_ l: Lang = .en, before: (Desk) -> Void = { _ in }, _ steps: (Desk, _ step: (CGEventType, CGEvent) -> Void) -> Void) -> String {
        let d = asked(l); var out: [String] = []
        d.tap.watchUser { _ in }; settle(d); before(d)
        d.tap.paste(selecting: 3) { out.append("ответ \($0)") }; settle(d)
        d.carriers += d.inTap { d.tap.takeSent() }
        steps(d) { type, e in
            let keys = d.inTap { d.tap.rehearse(type, e) }.sent.filter { $0.type == .keyDown }.map { e -> String in
                switch (e.getIntegerValueField(.keyboardEventKeycode), e.flags.intersection([.maskCommand, .maskShift])) {
                case (9, .maskCommand): return "⌘V"
                case (123, .maskShift): return "⇧←"
                case (let c, _): return "\(c)"
                }
            }
            out.append("[\(keys.joined(separator: " "))]")
        }
        settle(d)
        return out.joined(separator: " ")
    }
    func key() -> CGEvent { CGEvent(keyboardEventSource: nil, virtualKey: 124, keyDown: true)! }
    let click = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!
    let pasted = "ответ true [⌘V ⇧← ⇧← ⇧←]"
    expect("никто не мешал: вставка", story { d, step in step(.keyDown, d.carriers[0]) }, pasted)
    expect("клавиша до просьбы: вставки нет", story(before: { $0.press(124) }) { d, step in step(.keyDown, d.carriers[0]) }, "ответ false []")
    expect("клавиша до служебного нажатия: вставки нет", story { d, step in step(.keyDown, key()); step(.keyDown, d.carriers[0]) }, "[] ответ false []")
    expect("щелчок до служебного нажатия: вставки нет", story { d, step in step(.leftMouseDown, click); step(.keyDown, d.carriers[0]) }, "[] ответ false []")
    expect("клавиша после служебного нажатия: вставка уже отправлена", story { d, step in step(.keyDown, d.carriers[0]); step(.keyDown, key()) }, pasted + " []")
    expect("⌥ — не отмена", story { d, step in d.modifier(58, .maskAlternate); step(.keyDown, d.carriers[0]) }, pasted)
    expect("наблюдение прекращено, а действия человека помнятся", story(before: { $0.tap.watchUser(nil); settle($0); $0.press(124) }) { d, step in step(.keyDown, d.carriers[0]) }, "ответ false []")
    expect("новый жест отменённую вставку не оживляет", story { d, step in step(.keyDown, key()); d.tap.watchUser { _ in }; settle(d); step(.keyDown, d.carriers[0]) }, "[] ответ false []")
    expect("вставка отозвана: опоздавшее служебное нажатие ничего не печатает", story { d, step in d.tap.withdrawPaste(); settle(d); step(.keyDown, d.carriers[0]) }, "ответ false []")
    // Ждут сразу двое: «gi» набрано в русской раскладке, язык сменили, набрали «t», и тут же просьба вставить. Смена языка печатает ⌫ и «t» уже по-новому.
    let typed = { (d: Desk) in d.type("gi", .en); d.press(49, .maskCommand); d.type("t", .en); d.tap.watchUser { _ in }; settle(d) }
    expect("смена языка и вставка ждут вместе", story(.ru, before: { typed($0); $0.notice(.en) }) { d, step in for c in d.carriers { step(.keyDown, c) } }, "ответ true [51 17 ⌘V ⇧← ⇧← ⇧←] []")
    expect("вставка попросила раньше смены языка", story(.ru, before: typed) { d, step in d.notice(.en); for c in d.carriers { step(.keyDown, c) } }, "ответ true [51 17 ⌘V ⇧← ⇧← ⇧←] []")
    expect("клавиша человека применяет смену языка, но не вставку", story(.ru, before: { typed($0); $0.notice(.en) }) { d, step in step(.keyDown, key()); for c in d.carriers { step(.keyDown, c) } }, "[51 17] ответ false [] []")
}

/// Защита ввода включалась посреди набора: часть нажатий на экране есть, а перехват их не видел.
private func hiddenKeys() {
    /// Набрать видимое, скрытое и снова видимое. Всё до конца скрытого трогать нельзя, лишнего и пропавшего быть не должно.
    func check(_ what: String, on start: Lang, _ l: Lang, _ seen: String, _ hidden: String, _ rest: String, _ want: String) {
        let d = Desk(start)
        d.type(seen, l); d.hidden(hidden, l)
        let fixed = d.screen
        d.type(rest, l)
        let intact = d.screen.starts(with: fixed) && d.screen.count == fixed.count + rest.utf16.count
        expect(what, "\(d.story) \(intact ? "цело" : "испорчено, было «\(String(utf16CodeUnits: fixed, count: fixed.count))»")", want + " цело")
    }
    for end in [" ", ", ", ". ", "; "] { check("скрыта середина слова, в конце «\(end)»", on: .ru, .ru, "при", "в", "ет" + end, "привет\(end)|ru") }
    for end in [" ", ", ", ". ", "; ", "' "] { check("то же по-английски, в конце «\(end)»", on: .en, .en, "wi", "ndo", "ws" + end, "windows\(end)|en") }
    check("неверная раскладка, скрыта середина", on: .en, .ru, "пр", "ив", "ет ", "ghbdtn |en")
    check("неверная раскладка по-английски, скрыта середина", on: .ru, .en, "wi", "ndo", "ws ", "цштвщцы |ru")
    check("скрыт пробел между словами", on: .ru, .ru, "я", " ", "не ", "я не |ru")
    check("скрыт пробел, неверная раскладка", on: .en, .ru, "не", " ", "он ", "yt jy |en")
    check("скрыт ⌫", on: .ru, .ru, "привк", "<", "ет ", "привет |ru")
    check("скрыт ⌫, неверная раскладка", on: .en, .ru, "пп", "<", "ри ", "ghb |en")

    // Первое слово после защиты не трогаем вовсе, пусть даже все его буквы видны, а следующее исправляем как обычно.
    func story(_ start: Lang, _ steps: (Desk) -> Void) -> String { let d = Desk(start); steps(d); return d.story + d.asked.map { " \($0)" }.joined() }
    func blink(_ d: Desk) { d.hidden("", .en, timer: false) }
    func option(_ d: Desk) { d.modifier(58, .maskAlternate); d.modifier(58, []) }
    expect("защита мигнула посреди слова, ничего не скрыто", story(.en) { d in d.type("пр", .ru); blink(d); d.type("ивет мир ", .ru) }, "ghbdtn мир |ru ru")
    expect("защита мигнула перед первым словом в программе", story(.en) { d in blink(d); d.type("переключатель мир ", .ru) }, "gthtrk.xfntkm мир |ru ru")
    expect("верное слово и неверное следующее", story(.ru) { d in blink(d); d.type("привет ", .ru); d.type("github ", .en) }, "привет github |en en")
    expect("слово сомнительное, следующее уверенное", story(.en) { d in blink(d); d.type("ты знаешь ", .ru) }, "ns знаешь |ru ru")
    expect("два сомнительных: тронуто только второе", story(.en) { d in blink(d); d.type("ты не знаешь ", .ru) }, "ns не знаешь |ru ru")
    expect("после защиты щёлкнули: слово судится как после щелчка", story(.en) { d in
        d.type("п", .ru); blink(d)
        d.feed(.leftMouseDown, CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!); d.screen = []; d.type("привет ", .ru)
    }, "привет |ru ru")
    expect("«ПРивет» после защиты остаётся", story(.ru) { d in blink(d); d.type("ПРивет ПРивет ", .ru) }, "ПРивет Привет |ru")
    for (name, go) in [("⌘Space", { $0.press(49, .maskCommand) }), ("🌐", { $0.modifier(63, .maskSecondaryFn); $0.modifier(63, []) })] as [(String, (Desk) -> Void)] {
        for late in 0...3 {
            expect("\(name) посреди слова после защиты, опоздание \(late)", story(.ru) { d in
                d.type("g", .en); d.hidden("i", .en, timer: false); d.type("t", .en); go(d)
                d.type(String("hub is ".prefix(late)), .en); d.notice(.en); d.carry(); d.type(String("hub is ".dropFirst(late)), .en)
            }, "пшеhub is |en")
        }
    }
    expect("⌘Space после защиты, уведомление через два слова", story(.ru) { d in
        blink(d); d.type("gi", .en); d.press(49, .maskCommand); d.type("thub b b ", .en); d.notice(.en); d.carry()
    }, "пшthub b b |en")
    expect("⌥ на слове после защиты переводит видимое", story(.en) { d in d.type("п", .ru); d.hidden("р", .ru, timer: false); d.type("ивет", .ru); option(d); d.type(" ", .ru) }, "ghивет |ru ru")
    expect("⌥ ещё раз возвращает", story(.en) { d in blink(d); d.type("привет", .ru); option(d); option(d); d.type(" ", .ru) }, "ghbdtn |en ru en")
    func short(_ steps: (Desk) -> Void) -> String { story(.ru) { d in d.inTap { d.tap.engine.snippets = ["мск": "Москва"] }; steps(d) } }
    expect("сокращение после защиты не срабатывает, следующее — да", short { d in d.type("то", .ru); d.hidden("й", .ru, timer: false); d.type("мск мск ", .ru) }, "тоймск Москва |ru")
    expect("и после возврата через пробел не срабатывает", short { d in blink(d); d.type("мск ", .ru); d.press(51); d.type(" ", .ru) }, "мск |ru")
    expect("⌫ внутри слова после защиты", story(.en) { d in blink(d); d.type("приа", .ru); d.press(51); d.type("вет мир ", .ru) }, "ghbdtn мир |ru ru")
    expect("⌫ до начала видимого", story(.en) { d in d.type("п", .ru); d.hidden("р", .ru, timer: false); d.type("ива", .ru); for _ in 0..<3 { d.press(51) }; d.type("ивет мир ", .ru) }, "ghbdtn мир |ru ru")
    expect("⌫ через пробел обратно в слово", story(.en) { d in blink(d); d.type("приве ", .ru); d.press(51); d.type("т мир ", .ru) }, "ghbdtn мир |ru ru")
    expect("⌫ через пробел и до начала видимого", story(.en) { d in blink(d); d.type("при ", .ru); for _ in 0..<4 { d.press(51) }; d.type("привет мир ", .ru) }, "ghbdtn мир |ru ru")

    // Язык сменили, а уведомление пришло, когда защита уже прошла, или до неё.
    do {
        let d = Desk(.ru); d.type("до", .ru); d.press(49, .maskCommand); d.hidden("м", .ru); d.notice(.en); d.carry(); d.type("cat ", .en)
        expect("защита между ⌘Space и уведомлением", d.story, "домcat |en")
    }
    do {
        let d = Desk(.ru); d.type("gi", .en); d.press(49, .maskCommand); d.type("t", .en); d.notice(.en)
        let n = d.carriers.count; d.carriers = []; d.hidden("h", .en); d.type("ub ", .en)
        expect("защита вместо служебного нажатия: язык движок знает", "\(n) \(d.story)", "1 пшеhub |en")
    }

    do {
        let d = Desk(.en); var log = "\(d.tap.isWatching)"
        d.type("g", .en); log += " \(d.tap.isWatching)"
        usleep(200_000); log += " \(d.tap.isWatching)"
        d.press(36); usleep(80_000); log += " \(d.tap.isWatching)"
        expect("таймер: до набора, после буквы, через 0,2 с, после Enter", log, "false true true true")
        d.tap.memory = 0.2; d.press(36); usleep(120_000); log = "\(d.tap.isWatching)"
        usleep(200_000); log += " \(d.tap.isWatching)"
        d.press(124); log += " \(d.tap.isWatching)"
        expect("таймер: срок не вышел, вышел, снова клавиша", log, "true false true")
    }
    do {
        let d = Desk(.en); d.press(36); d.hidden("gh", .en)
        var log = "\(d.tap.isWatching)"
        d.type("b", .en); log += " \(d.tap.isWatching)"
        expect("таймер: защита замечена и память пуста, потом буква", log, "false true")
    }
    do {
        let d = Desk(.en); d.secure.on = true
        for _ in 0..<20 { d.press(8); usleep(10_000) }
        expect("таймер срабатывает и при частых нажатиях", "\(d.tap.engine.strokes.count < 20)", "true")
    }

    // Скрыто самое начало слова, а помнить движку ещё нечего.
    let click = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!
    for (name, go) in [("Enter", { $0.press(36) }), ("Enter и 0,3 с", { $0.press(36); usleep(300_000) }), ("стрелки", { $0.press(124) }), ("щелчка", { $0.feed(.leftMouseDown, click) }),
                       ("смены программы", { d in d.inTap { d.tap.prepare(7, .full) } })] as [(String, (Desk) -> Void)] {
        expect("начало скрыто после \(name): сокращение", short { d in go(d); d.screen = []; d.hidden("той", .ru); d.type("мск мск ", .ru) }, "тоймск Москва |ru")
        expect("начало скрыто после \(name): неверная раскладка", story(.en) { d in go(d); d.screen = []; d.hidden("при", .ru); d.type("вет мир ", .ru) }, "ghbdtn мир |ru ru")
    }
    expect("удержанная буква в слове после защиты", story(.en) { d in blink(d); d.type("п", .ru); for _ in 0..<2 { d.press(5, again: true) }; d.type("ривет мир ", .ru) }, "ggghbdtn мир |ru ru")
}

/// Случайные слова, у каждого скрыт случайный отрезок.
private func hiddenSweep() {
    struct Dice: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s ^ (s >> 29) } }
    var dice = Dice(s: 20261225)
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    for l in [Lang.ru, .en] {
        let words = try! String(contentsOf: root.appendingPathComponent(l == .ru ? "Data/ru.words" : "Data/en.words"), encoding: .utf8).split(separator: "\n").map { String($0.prefix { $0 != "\t" }) }
        for start in [l, l.other] {
            let d = Desk(start), usable = words.filter { $0.utf16.count > 2 && $0.utf16.allSatisfy { d.keys[l]![$0] != nil } }
            var bad: [String] = [], missed: [String] = [], n = 0
            while n < 750 {
                n += 1
                func word() -> String { usable.randomElement(using: &dice)! }
                let mark = ["", "", ",", ".", ";", "'"].filter { $0.utf16.allSatisfy { d.keys[l]![$0] != nil } }.randomElement(using: &dice)!
                let start2 = word() + mark + " " + word() + " ", text = Array((start2 + word() + " ").utf16), last = start2.utf16.count
                // Скрыто самое начало: память пуста, и заметить защиту может только настоящий таймер.
                let fromStart = n <= 15, a = fromStart ? 0 : Int.random(in: 1..<last - 1, using: &dice), b = min(last - 1, a + Int.random(in: 1...6, using: &dice))
                let edge = text[b...].firstIndex(of: 32)! + 1, next = edge..<text[edge...].firstIndex(of: 32)!
                func part(_ r: Range<Int>) -> String { String(utf16CodeUnits: Array(text[r]), count: r.count) }
                d.inTap { d.tap.layoutChanged(to: start, byUser: false); d.tap.engine.reset() }
                d.system = start; d.screen = []
                if fromStart { d.press(36); d.screen = [] }
                d.type(part(0..<a), l); d.hidden(part(a..<b), l, timer: fromStart)
                // Всё до первого пробела после скрытого остаётся как набрано.
                let kept = d.screen + text[b..<edge].map { $0 == 32 ? 32 : Desk.pair[d.system].char(d.keys[l]![$0]!.code, shift: d.keys[l]![$0]!.shift, caps: false) }
                d.type(part(b..<text.count), l)
                let shown = "\(part(0..<a))[\(part(a..<b))]\(part(b..<text.count))→\(String(utf16CodeUnits: d.screen, count: d.screen.count))"
                if !d.screen.starts(with: kept) || d.screen.count != text.count { bad.append(shown) } else if d.screen[next] != text[next] { missed.append(shown) }
            }
            expect("\(l), набрано в раскладке \(start): тронуто из \(n)", "\(bad.count) \(bad.prefix(3).joined(separator: " · "))", "0 ")
            let right = 100 * Double(n - bad.count - missed.count) / Double(n)
            expect(String(format: "    следующее слово верно: %.1f %%", right), right >= 95 ? "да" : "нет: \(missed.prefix(3).joined(separator: " · "))", "да")
        }
    }
}

/// Защита ввода включалась, пока правится выделенный текст.
private func hiddenSelection() {
    let board = NSPasteboard(name: .init("local.tumbler.livetest.units"))
    defer { board.releaseGlobally() }
    func write(_ s: String) { board.clearContents(); board.setString(s, forType: .string) }
    func run(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    /// `reply` — что происходит, пока ждём ответа на ⌘C; `beforePaste` — ответ уже принят. Итог через `wait` секунд.
    func story(_ wait: Double, reply: (Desk) -> Void, beforePaste: @escaping (Desk) -> Void = { _ in }) -> String {
        let d = Desk(.en); d.modifier(58, .maskAlternate); d.modifier(58, [])
        var swapped = 0
        let editor = SelectionEditor(tap: d.tap, board: board) { beforePaste(d); return Desk.pair }
        editor.onSwapped = { _ in swapped += 1 }
        write("прежнее содержимое")
        editor.run(.convert); run(0.03); reply(d); run(wait)
        let pastes = d.inTap { d.tap.takeSent() }.filter { $0.type == .keyDown && $0.getIntegerValueField(.keyboardEventKeycode) == 9 }.count
        return "\(pastes) \(swapped) | \(board.string(forType: .string) ?? "пусто")"
    }
    expect("защита в окне ожидания, человек вырезал: не затёрто", story(2, reply: { d in
        d.secure.on = true; run(0.05); write("вырезал сам"); d.secure.on = false
    }), "0 0 | вырезал сам")
    expect("защита вместо служебного нажатия: буфер возвращён сразу", story(0.3, reply: { _ in write("ghbdtn") }, beforePaste: { $0.secure.on = true }), "0 0 | прежнее содержимое")
    expect("то же, но главный поток занят: защиту замечает таймер", story(2, reply: { d in
        d.secure.on = true; usleep(80_000); write("вырезал сам"); d.secure.on = false
    }), "0 0 | вырезал сам")

    do {
        // ⌥ сразу после защиты: видимых букв нет, жест уходит к выделенному тексту.
        let d = Desk(.ru), editor = SelectionEditor(tap: d.tap, board: board) { Desk.pair }
        d.tap.onSelection = { g in DispatchQueue.main.async { editor.run(g) } }
        d.inTap { d.tap.engine.snippets = ["мск": "Москва"] }
        d.hidden("", .ru, timer: false); d.modifier(58, .maskAlternate); d.modifier(58, []); run(0.05)
        d.type("мск мск ", .ru)
        expect("⌥ после защиты пометку слова не снимает", d.story, "мск Москва |ru")
        run(1.7)
    }
    do {
        // Прежний буфер читается дольше, чем ждут ответа на ⌘C.
        let d = Desk(.en), editor = SelectionEditor(tap: d.tap, board: board) { Desk.pair }
        var swapped = 0
        editor.onSwapped = { _ in swapped += 1 }
        d.modifier(58, .maskAlternate); d.modifier(58, [])
        let slow = SlowProvider { usleep(3_200_000) }, item = NSPasteboardItem()
        item.setDataProvider(slow, forTypes: [.string]); board.clearContents(); board.writeObjects([item])
        editor.run(.convert); run(0.1); write("ghbdtn"); run(0.2)
        let pastes = d.inTap { d.tap.takeSent().flatMap { d.tap.rehearse(.keyDown, $0).sent } }.filter { $0.type == .keyDown && $0.getIntegerValueField(.keyboardEventKeycode) == 9 }.count
        run(0.1); let pasted = board.string(forType: .string) ?? "пусто"; run(2.5)
        expect("прежний буфер читался 3,2 с: правка вставлена, буфер возвращён", "\(pastes) \(swapped) \(pasted) | \(board.string(forType: .string) ?? "пусто")", "1 1 привет | прежнее содержимое")
    }
}
