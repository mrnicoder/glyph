import AppKit
import Carbon
import Core
import Input

final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {

    /// Случаи, когда нажатия или правки пропали. Только в памяти, с запуска программы; о самом тексте здесь ничего нет.
    struct Losses: Equatable {
        var timeouts = 0, lastTimeout: Date?
        var edits = 0
    }

    let settings = Settings()
    @Published private(set) var state = AppState.needsPermission
    @Published private(set) var trusted = false
    @Published private(set) var rival = false
    @Published private(set) var hasLayouts = false
    /// Программа работала и перестала: об этом надо сказать, а не молчать.
    @Published private(set) var interrupted = false
    @Published private(set) var settingsFailed = false
    /// Правки не доходят: их съедает другая программа.
    @Published private(set) var blocked = false
    @Published private(set) var losses = Losses()
    var language: Lang? { switcher.current }

    private let switcher = LayoutSwitcher()
    private var tap: KeyboardTap?
    private var selection: SelectionEditor?
    private var status: StatusItem!
    private var windows: Windows!
    private var timer: Timer?
    private var running = false
    private var watchingApps: NSKeyValueObservation?
    private var awake: NSObjectProtocol?
    private var appliedModes: [String: Mode] = [:]
    /// macOS не включила раскладку, о которой просили.
    private var layoutStuck = false
    /// С какого времени без перерыва включена защита ввода.
    private var secureSince: Double?
    /// Вторая копия просит работающую показать окно.
    private static let showWindow = Notification.Name("local.tumbler.showWindow")

    static let rivals: Set<String> = ["ru.yandex.desktop.PuntoSwitcher"]

    /// С macOS 27.3 раздел настроек называется иначе и доступ можно дать лишь к отдельным программам.
    static let partialAccessExists: Bool = { if #available(macOS 27.3, *) { return true } else { return false } }()
    static let accessSection = partialAccessExists ? "Обход защиты системы и приложений" : "Универсальный доступ"

    /// Единственный адрес, который открывает программа (это проверяет verify.sh).
    private static let accessSettings = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"

    /// Вопрос о полном доступе: AXIsProcessTrusted() отвечает «да» и при частичном. Констант нет в SDK 26.5,
    /// поэтому берём их по имени. nil — macOS старше 27.3, частичного доступа там нет.
    private static let fullAccess: CFDictionary? = {
        let anywhere = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let key = dlsym(anywhere, "kAXTrustedCheckOptionTargetBundleIdentifier"),
              let all = dlsym(anywhere, "kAXTrustedCheckTargetAllApplications") else { return nil }
        func string(_ p: UnsafeMutableRawPointer) -> String { p.assumingMemoryBound(to: CFString.self).pointee as String }
        return [string(key): string(all)] as CFDictionary
    }()

    func applicationDidFinishLaunching(_ n: Notification) {
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        let center = DistributedNotificationCenter.default()
        if let working = copies.first(where: { $0.processIdentifier != getpid() }) {
            // Уступить место работающей копии. Сама по себе активация окна не открывает, поэтому ещё и просьба, без данных.
            working.activate()
            center.postNotificationName(Self.showWindow, object: nil, userInfo: nil, deliverImmediately: true)
            NSApp.terminate(nil)
            return
        }
        center.addObserver(self, selector: #selector(openWindow), name: Self.showWindow, object: nil, suspensionBehavior: .deliverImmediately)
        status = StatusItem(self)
        windows = Windows(self)

        if let url = Bundle.main.url(forResource: "model", withExtension: "bin"), let model = LanguageModel(url: url) { build(model) }

        switcher.onChange = { [weak self] in self?.layoutChanged() }
        switcher.onReload = { [weak self] in self?.layoutsReloaded() }
        settings.onChange = { [weak self] in self?.applySettings() }
        let c = NSWorkspace.shared.notificationCenter
        // Уведомлений о запуске программ из строки меню macOS не шлёт, а Punto именно такая. Поэтому следим за самим списком.
        watchingApps = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async { self?.appsChanged() }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            c.addObserver(self, selector: #selector(tick), name: name, object: nil)
        }
        c.addObserver(self, selector: #selector(forget), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)

        // Не усыплять программу, пока она в фоне: переключение раскладки не должно ждать пробуждения.
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "исправление раскладки при наборе")
        c.addObserver(self, selector: #selector(activated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        applySettings()
        warmUp()
        // Раз в секунду: не отозвано ли разрешение. Если отозвано, перехват надо убрать сразу, иначе macOS может придержать клавиатуру.
        let t = Timer(timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
        appsChanged()
        if !state.isReady { windows.showWelcome() }
    }

    func applicationWillTerminate(_ n: Notification) { tap?.stop() }

    /// Повторный запуск из Finder открывает настройки.
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { openWindow(); return false }

    @objc private func openWindow() { if state.isReady { windows.showSettings() } else { windows.showWelcome() } }

    // MARK: Сборка частей

    private func build(_ model: LanguageModel) {
        // Пока раскладок нет, движок ни к чему не подключён: перехват в этом состоянии не включается.
        let empty = LayoutTable(chars: [UInt16](repeating: 0, count: 512))
        let engine = Engine(detector: Detector(model: model, layouts: switcher.pair ?? LayoutPair(en: empty, ru: empty)), lang: switcher.current ?? .en)
        let tap = KeyboardTap(engine: engine)
        self.tap = tap

        tap.onSwitch = { [weak self, weak tap] l, n in
            DispatchQueue.main.async {
                guard let self, let tap else { return }
                self.turnOn(l) { [weak self] ok in
                    let real = self?.switcher.current
                    tap.perform { if ok { tap.confirm(l, n) } else { tap.refuse(n, actual: real) } }
                }
            }
        }
        tap.onLost = { [weak self] in DispatchQueue.main.async { self?.losses.edits += 1 } }
        tap.onTimeout = { [weak self] in DispatchQueue.main.async { self?.losses.timeouts += 1; self?.losses.lastTimeout = Date() } }
        tap.onEdit = { [weak self] automatic in
            DispatchQueue.main.async { if automatic, self?.settings.stored.sound == true { NSSound(named: "Pop")?.play() } }
        }
        tap.onTrouble = { [weak self] on in
            DispatchQueue.main.async { self?.blocked = on; if on { self?.windows.showWelcome() } }
        }
        engine.onRejected = { [weak self] w in
            DispatchQueue.main.async {
                guard let self, !self.settings.stored.never.contains(w) else { return }
                self.settings.stored.never.append(w)
            }
        }
        engine.onAccepted = { [weak self] w in
            DispatchQueue.main.async { self?.settings.stored.never.removeAll { $0 == w } }
        }
        let selection = SelectionEditor(tap: tap) { [weak self] in self?.switcher.pair }
        selection.onSwapped = { [weak self] l in self?.selectLayout(l) }
        self.selection = selection
        // В терминале выделенный текст не заменить: вставка попадёт в командную строку.
        tap.onSelection = { [weak self, weak engine] g in
            guard let engine, engine.mode != .toLatinOnly else { return }
            DispatchQueue.main.async { self?.selection?.run(g) }
        }
    }

    private func applySettings() {
        guard let tap else { return }
        let s = settings.stored, modes = settings.modes
        let rulesChanged = modes != appliedModes
        appliedModes = modes
        let snippets = Abbreviations.table(s.snippets.map { ($0.short, $0.text) })
        tap.perform {
            let e = tap.engine
            e.autoSwitch = s.autoSwitch
            e.fixTwoCapitals = s.twoCapitals
            e.never = Set(s.never)
            e.snippets = snippets
            tap.hotKey = s.hotKey
            tap.extraGestures = s.extraGestures
            tap.modeFor = { pid in NSRunningApplication(processIdentifier: pid)?.bundleIdentifier.flatMap { modes[$0] } ?? .full }
            // Только если изменились правила: иначе отмена слова стирала бы память и повторное ⌥ не сработало бы.
            if rulesChanged { tap.forgetTarget() }
        }
        refresh()
    }

    /// Всё медленное, что бывает только один раз, — до первой клавиши: словарь с диска и справка о программах.
    private func warmUp() {
        if let url = Bundle.main.url(forResource: "model", withExtension: "bin") {
            DispatchQueue.global(qos: .userInitiated).async {
                guard let f = try? FileHandle(forReadingFrom: url) else { return }
                while let d = try? f.read(upToCount: 1 << 20), !d.isEmpty {}
            }
        }
        guard let tap else { return }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? getpid()
        tap.perform {
            tap.prepare(front, tap.modeFor(front))
            for w in ["ghbdtn", "hello"] { for l in [Lang.en, .ru] { _ = tap.engine.detector.model.word(w, l) } }
        }
    }

    /// Перешли в другую программу: её правило узнаём сразу, а не при первом нажатии.
    @objc private func activated(_ n: Notification) {
        guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, let tap else { return }
        let pid = a.processIdentifier, mode = a.bundleIdentifier.map(settings.mode) ?? .full
        tap.perform { tap.prepare(pid, mode) }
    }

    // MARK: Состояние

    @objc private func forget() { if let tap { tap.perform { tap.engine.reset() } } }

    /// Открыта или закрыта какая-то программа. Не Punto ли? Только по событию: опрашивать всех каждую секунду дорого.
    private func appsChanged() {
        let r = Self.rivals.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).allSatisfy(\.isTerminated) }
        if rival != r { rival = r }
        tick()
    }

    @objc private func tick() {
        let ok = Self.fullAccess.map { AXIsProcessTrustedWithOptions($0) } ?? AXIsProcessTrusted()
        if trusted != ok { trusted = ok; windows.levelWelcome() }
        // Открыто поле пароля: macOS прячет от нас нажатия, а всё, что было до него, лучше забыть.
        let secure = IsSecureEventInputEnabled()
        if running, secure { forget() }
        secureSince = secure ? secureSince ?? ProcessInfo.processInfo.systemUptime : nil
        if let tap, running { tap.perform { tap.stayWarm() } }
        refresh()
    }

    private func refresh() {
        let pair = switcher.en != nil && switcher.ru != nil
        if hasLayouts != pair { hasLayouts = pair }
        let new = AppState(Facts(hasModel: tap != nil, rival: rival, hasLayouts: pair, trusted: trusted, language: switcher.current,
                                 autoSwitch: settings.stored.autoSwitch, layoutStuck: layoutStuck,
                                 secureSeconds: secureSince.map { ProcessInfo.processInfo.systemUptime - $0 }, secureApp: secureSince == nil ? nil : Self.secureApp()))
        let shouldRun = new.isReady
        if let tap {
            if shouldRun && !(running && tap.isRunning) { running = tap.start() } else if !shouldRun && running { tap.stop(); running = false }
            let paused = switcher.current == nil
            tap.perform { if tap.paused != paused { tap.paused = paused } }
        }
        let final = shouldRun && !running ? .needsPermission : new
        let before = state
        if state != final { state = final }
        status.update()
        if final.isReady {
            interrupted = false
        } else if before.isReady {
            interrupted = true
            NSSound(named: "Basso")?.play()
            windows.showWelcome()
        }
    }

    /// Кто включил защиту ввода, если macOS это сообщает.
    private static func secureApp() -> String? {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any], let pid = session["kCGSSessionSecureInputPID"] as? Int32 else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.localizedName
    }

    private func layoutChanged() {
        layoutStuck = false
        if let l = switcher.current, let tap {
            // Раскладку, которую macOS меняет сама при переходе в другое окно, человек осознанно не выбирал.
            let byUser = Date().timeIntervalSince(lastActivation) > 0.5
            tap.perform { tap.layoutChanged(to: l, byUser: byUser) }
        }
        refresh()
    }
    private var lastActivation: Date { status.lastActivation }

    private func layoutsReloaded() {
        if let pair = switcher.pair, let tap { tap.perform { tap.engine.reset(); tap.engine.detector.layouts = pair } }
        refresh()
    }

    // MARK: Действия из меню и окон

    func selectLayout(_ l: Lang) {
        turnOn(l) { [weak self] _ in
            // Движку — настоящая раскладка, даже если просьба не удалась.
            if let tap = self?.tap, let real = self?.switcher.current { tap.perform { tap.layoutChanged(to: real, byUser: false) } }
        }
    }

    /// Включает раскладку. Неудача видна в строке меню, пока раскладка не переключится.
    private func turnOn(_ l: Lang, then done: @escaping (Bool) -> Void) {
        switcher.select(l) { [weak self] ok in
            self?.layoutStuck = !ok
            done(ok)
            self?.refresh()
        }
    }

    func editSelection(_ g: Gesture) {
        // Меню должно закрыться, а фокус — вернуться в программу.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.selection?.run(g) }
    }

    func openAccessSettings() { settingsFailed = !NSWorkspace.shared.open(URL(string: Self.accessSettings)!) }

    func showSettings() { windows.showSettings() }
    func showWelcome() { windows.showWelcome() }
}
