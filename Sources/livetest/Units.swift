// То, что проверяется без окна и без разрешений: жесты, состояния, автозамены.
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

func units() { gestures(); states(); badges(); abbreviations(); switching(); languageKeys() }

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
    expect("подсказка", secure.hint, "Glyph: отдыхает: включена защита ввода (поле пароля)")
    expect("с именем программы", Badge(.secureInput(by: "Safari"), .en).hint, "Glyph: отдыхает: включена защита ввода (поле пароля), программа «Safari»")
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

/// Смена языка с клавиатуры, настоящий путь события через `KeyboardTap`. Ни одно нажатие никуда не отправляется.
private func languageKeys() {
    final class Desk {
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
        init(_ l: Lang) {
            system = l
            tap = KeyboardTap(engine: Engine(detector: Detector(model: Desk.model, layouts: Desk.pair), lang: l))
            tap.onSwitch = { [unowned self] l, n in asked.append(l); system = l; tap.confirm(l, n) }
        }
        func feed(_ type: CGEventType, _ e: CGEvent) {
            let r = tap.rehearse(type, e)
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
        func notice(_ l: Lang) { system = l; tap.layoutChanged(to: l, byUser: true); carriers += tap.takeSent() }
        func carry() { let c = carriers; carriers = []; for e in c { feed(.keyDown, e) } }
        var story: String { "\(String(utf16CodeUnits: screen, count: screen.count))|\(tap.engine.lang)" }
    }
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
