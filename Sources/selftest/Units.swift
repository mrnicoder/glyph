import Core
import Foundation

private var passed = 0, failed = 0

private func check(_ name: String, _ got: String, _ want: String) {
    if got == want { passed += 1 } else { failed += 1; print("✗ \(name)\n    ожидалось: \(want)\n    получено:  \(got)") }
}
private func check(_ name: String, _ ok: Bool) {
    if ok { passed += 1 } else { failed += 1; print("✗ \(name)") }
}

/// Набирает текст клавишами его языка при включённой раскладке `on`.
private func typed(_ text: String, on l: Lang, _ setup: (Typist) -> Void = { _ in }, layouts pair: LayoutPair = layouts, finish: Bool = true) -> Typist {
    let t = Typist(model: model, layouts: pair, start: l)
    t.start(l)
    setup(t)
    _ = t.type(text, switching: false, finish: finish)
    return t
}

/// То же, что `typed`, но курсор поставлен щелчком: слева может быть начало слова.
private func clicked(_ text: String, on l: Lang) -> Typist {
    let t = Typist(model: model, layouts: layouts, start: l)
    t.start(l, caution: Engine.midWordCaution)
    _ = t.type(text, switching: false, finish: false)
    return t
}

/// Курсор посреди слова.
private func endings() {
    // — курсор поставили щелчком: набранное может быть концом слова
    for w in ["ые", "ых", "ет", "ен", "ут", "ый"] { check("конец слова: \(w)", clicked("\(w) ", on: .ru).field.string, "\(w) ") }
    for w in ["ns", "ds", "gh"] { check("конец слова: \(w)", clicked("\(w) ", on: .en).field.string, "\(w) ") }
    check("после щелчка: длинное слово исправлено", clicked("привет ", on: .en).field.string, "привет ")
    check("после щелчка: короткое слово исправлено следующим", clicked("ты знаешь ", on: .en).field.string, "ты знаешь ")
    check("после щелчка и пробела слово целое", clicked(" ты ", on: .en).field.string, " ты ")
    check("новое поле: слово целое", typed("ты ", on: .en, finish: false).field.string, "ты ")
    var t = clicked("ые ", on: .ru)
    t.backspace(3); _ = t.type("ые ", switching: false, finish: false)
    check("стёр всё и дописал снова", t.field.string, "ые ")
    t = typed("", on: .ru, finish: false)
    t.backspace(); _ = t.type("ые ", switching: false, finish: false)
    check("стирание незнакомого текста", t.field.string, "ые ")
}

/// Программный код при верной раскладке.
private func code() {
    // — код внутри одного слова
    for s in ["ns_cookies ", "ns_headers: ", "_http_vsn ", "self._http_vsn) ", "ESCAPE_DCT ", "fds_to_keep ", "b'' ", "b'') ", "r\"\"\" ", "r\"\"\"^ ", "re.compile(r\"\"\" ", "{type(dct).__name__} ", "(\\d\\d): ", "r\"(\\d\\d) "] {
        check("код: \(s)", typed(s, on: .en, finish: false).field.string, s)
    }
    // «/» русской раскладки — та же клавиша, что «|»: это не программный код
    check("не код: уд/мин", typed("уд/мин ", on: .en, finish: false).field.string.hasSuffix("мин "))
    // — исправлено на ходу, а человек вернул раскладку и печатает дальше
    var t = typed("fcn", on: .en, finish: false)
    check("исправлено на ходу", t.field.string, "аст")
    t.engine.layoutChanged(to: .en, byUser: true); _ = t.type("tl", switching: false, finish: false)
    check("вернул раскладку посреди слова", t.field.string, "fcntl")
    t = typed("Figma", on: .ru, finish: false)
    t.engine.layoutChanged(to: .ru, byUser: true); _ = t.type("ми", switching: false, finish: false)
    check("готовое слово при смене раскладки остаётся", t.field.string, "Figmaми")
}

/// После правки человек сам включил английскую: вернуть надо то, что было набрано, а не «другую от нынешней» раскладку.
private func returned() {
    let t = typed("привет-", on: .en, finish: false)
    check("исправлено до дефиса", t.field.string, "привет-")
    t.engine.layoutChanged(to: .en, byUser: true)
    _ = t.type("xqzvkj ", switching: false, finish: false)
    check("случайные буквы: возвращена исходная раскладка", "\(t.field.string)\(t.engine.lang)", "ghbdtn-xqzvkj en")
    let m = typed("привет ", on: .en, finish: false)
    m.engine.layoutChanged(to: .en, byUser: true); m.hotkey()
    check("отмена после смены раскладки", "\(m.field.string)\(m.engine.lang)", "ghbdtn en")
}

/// Автозамена, память, раскладки.
private func rules() {
    // — автозамена подчиняется правилам программы
    func expanded(_ s: String, _ keys: [String: String], on l: Lang, _ mode: Mode = .full, auto: Bool = true, enter: Bool = false) -> String {
        let t = typed(s, on: l, { $0.engine.mode = mode; $0.engine.autoSwitch = auto; $0.engine.snippets = keys }, finish: false)
        if enter { t.enter() } else { t.space() }
        return String(t.field.string.dropLast())
    }
    check("автозамена: только по клавише", expanded("мск", ["мск": "Москва"], on: .ru, .manualOnly), "мск")
    check("автозамена: не вмешиваться", expanded("мск", ["мск": "Москва"], on: .ru, .off), "мск")
    check("автозамена: терминал, Enter", expanded("ls", ["ls": "rm -rf build"], on: .en, .toLatinOnly, enter: true), "ls")
    check("автозамена: терминал, пробел", expanded("ls", ["ls": "ls -la"], on: .en, .toLatinOnly), "ls -la")
    check("автозамена: терминал, пробел, две строки", expanded("ls", ["ls": "ls -la\nrm -rf build"], on: .en, .toLatinOnly), "ls")
    check("автозамена: Enter", expanded("мск", ["мск": "Москва"], on: .ru, enter: true), "Москва")
    check("автозамена без автоисправления", expanded("мск", ["мск": "Москва"], on: .ru, auto: false), "Москва")
    // — регистр и раскладка сокращения не важны
    for key in ["МСК", "Мск", "мск"] {
        for s in ["МСК", "Мск", "мск"] {
            for l in [Lang.ru, .en] { check("сокращение «\(key)», набрано «\(s)» при \(l)", expanded(s, [key: "Москва"], on: l), "Москва") }
        }
    }
    let pair = ["мск": "Москва", "МСК": "московское время"]
    for l in [Lang.ru, .en] {
        check("точное совпадение важнее: мск", expanded("мск", pair, on: l), "Москва")
        check("точное совпадение важнее: МСК", expanded("МСК", pair, on: l), "московское время")
    }

    // — после сброса набранного нет ни в одном буфере
    let t = typed("секретноеслово", on: .ru, finish: false)
    let buffers = { Mirror(reflecting: t.engine.detector).children.compactMap { $0.value as? [UInt8] } }
    check("буфер чтения найден и заполнен", buffers().contains { $0.contains { $0 != 0 } })
    t.engine.reset()
    check("сброс затирает буфер чтения", buffers().allSatisfy { $0.allSatisfy { $0 == 0 } })

    // — английская раскладка — только с языком «en», а не любая латинская
    let known = Dictionary(SystemLayouts.sources(all: true).map { ($0.id.replacingOccurrences(of: "com.apple.keylayout.", with: ""), $0.lang) }, uniquingKeysWith: { a, _ in a })
    for id in ["ABC", "US", "British", "British-PC", "Australian", "Canadian", "Irish", "Dvorak", "Dvorak-Left", "Dvorak-Right", "DVORAK-QWERTYCMD", "Colemak", "USExtended", "USInternational-PC", "ABC-India"] {
        check("английская раскладка: \(id)", known[id] == .en)
    }
    for id in ["Russian", "RussianWin"] { check("русская раскладка: \(id)", known[id] == .ru) }
    for id in ["German", "French", "Spanish", "Polish", "PolishPro", "Turkish", "ABC-QWERTZ", "ABC-AZERTY"] { check("посторонняя раскладка: \(id)", known[id] == nil) }
}

func units() {
    // — обе стороны, знаки препинания, регистр
    for s in ["привет, как дела? ", "я думаю, что это хорошо", "Ёлка стоит дома", "Объясни ещё раз", "жёлтый щенок", "люблю тебя", "хочу есть", "это юла", "кто-то пришёл", "ПРИВЕТ всем",
              "hello, how are you?", "I don't know", "let's go home", "a good day", "https://github.com ok", "write to me at info@mail.com please"] {
        check("вслепую: \(s)", typed(s, on: .en, finish: !s.hasSuffix(" ")).field.string, s)
        check("вслепую: \(s)", typed(s, on: .ru, finish: !s.hasSuffix(" ")).field.string, s)
    }
    // — исправление до Enter, раскладка переключена
    var t = typed("да", on: .en)
    check("Enter: слово исправлено до отправки", t.field.string, "да")
    check("Enter: раскладка стала русской", t.engine.lang == .ru)
    // — короткие слова задним числом
    check("я думаю", typed("я думаю ", on: .en, finish: false).field.string, "я думаю ")
    check("и в Figma", typed("в Figma лежит макет ", on: .en, finish: false).field.string, "в Figma лежит макет ")
    check("скачал Telegram и поставил", typed("скачал Telegram и поставил ", on: .en, finish: false).field.string, "скачал Telegram и поставил ")
    // — на ходу, не дожидаясь пробела: важно для поиска
    check("на ходу: привет", typed("приве", on: .en, finish: false).field.string, "приве")
    check("на ходу: spotify", typed("spoti", on: .ru, finish: false).field.string, "spoti")
    // — знак, набранный уже осознанно
    t = Typist(model: model, layouts: layouts, start: .en); t.start(.en)
    for (c, sh) in [(5, false), (4, false), (11, false), (2, false), (17, false), (45, false), (43, false)] as [(UInt8, Bool)] { t.press(c, shift: sh) }
    t.space()
    check("«ghbdtn,» при ранней правке", t.field.string.hasPrefix("привет"))

    // — отмена горячей клавишей
    t = typed("привет ", on: .en, finish: false)
    t.hotkey()
    check("отмена возвращает набранное", t.field.string, "ghbdtn ")
    check("отмена возвращает раскладку", t.engine.lang == .en)
    check("слово запомнено", t.engine.never == ["ghbdtn"])
    t.enter()
    let before = t.field.string
    _ = t.type("привет", switching: false)
    check("запомненное слово больше не трогаем", String(t.field.string.dropFirst(before.count)), "ghbdtn")
    // — отмена посреди слова: запоминается слово целиком
    t = typed("приве", on: .en, finish: false)
    t.hotkey()
    check("отмена посреди слова", t.field.string, "ghbdt")
    t.press(45, shift: false); t.space()
    check("допечатано без новой правки", t.field.string, "ghbdtn ")
    check("запомнено целиком", t.engine.never == ["ghbdtn"])
    // — отмена вместе с подхваченными словами
    t = typed("я думаю ", on: .en, finish: false)
    t.hotkey()
    check("отмена вместе с подхваченным «z»", t.field.string, "z levf. ")
    // — ручной перевод туда и обратно
    t = typed("here ", on: .ru, finish: false)
    let shown = t.field.string
    t.hotkey(); let once = t.field.string; t.hotkey()
    check("ручной перевод", once != shown && t.field.string == shown)
    t = typed("слово ", on: .ru, finish: false); t.hotkey()
    check("перевод верного слова", t.field.string, "ckjdj ")
    t.hotkey()
    check("и обратно", t.field.string, "слово ")
    // — смешанное слово
    for w in ["html-страница ", "по-моему ", "из-за ", "какой-нибудь ", "веб-дизайн ", "IT-отдел ", "по-русски ", "когда-то ", "да/нет ", "(наверное) ", "5мин ", "10км ", "я-то ", "x-координата ", "100г ", "3шт. и "] {
        check("составное: \(w)", typed(w, on: .en, finish: false).field.string, w)
    }
    for w in ["html-страница ", "x-ray ", "wi-fi ", "e-mail ", "open-source ", "and/or ", "drag-and-drop "] {
        check("составное: \(w)", typed(w, on: .ru, finish: false).field.string, w)
    }

    // — автозамена
    t = typed("сув ", on: .ru, { $0.engine.snippets = ["сув": "С уважением,"] }, finish: false)
    check("автозамена", t.field.string, "С уважением, ")
    t = typed("сув ", on: .en, { $0.engine.snippets = ["сув": "С уважением,"] }, finish: false)
    check("автозамена в чужой раскладке", t.field.string, "С уважением, ")
    // — две заглавные
    check("две заглавные", typed("ПРивет ", on: .ru, finish: false).field.string, "Привет ")
    t = typed("ПРивет ", on: .ru, finish: false); t.hotkey()
    check("две заглавные: отмена", t.field.string, "ПРивет ")
    for s in ["ТЗшка ", "IDs ", "ЖКХ ", "PDFs ", "МКАД ", "iOS ", "eBay "] { check("не трогать: \(s)", typed(s, on: Typist.script(s.utf16.first!)!, finish: false).field.string, s) }

    // — терминал: латиница неприкосновенна, русская раскладка исправляется, Enter ничего не меняет
    let term: (Typist) -> Void = { $0.engine.mode = .toLatinOnly }
    check("терминал: git status", typed("git status ", on: .ru, term, finish: false).field.string, "git status ")
    check("терминал: привет в en", typed("привет ", on: .en, term, finish: false).field.string, "ghbdtn ")
    check("терминал: ls + Enter", typed("ls", on: .ru, term).field.string, "ды")
    // — выключено: только по клавише
    t = typed("привет ", on: .en, { $0.engine.autoSwitch = false }, finish: false)
    check("авто выключено", t.field.string, "ghbdtn ")
    t.hotkey(); check("но клавиша работает", t.field.string, "привет ")

    // — растянутые слова и смех
    for s in ["нуууу ", "ооочень ", "ахахаха ", "хахаха ", "мммм ", "дааа ", "ааааа "] { check("растянутое: \(s)", typed(s, on: .ru, finish: false).field.string, s) }
    for s in ["nooooo ", "hahaha ", "yesss ", "hmmmm ", "aaaaa "] { check("растянутое: \(s)", typed(s, on: .en, finish: false).field.string, s) }

    // — пароли и коды: не менять и не запоминать
    var rng = SystemRandomNumberGenerator()
    let pool = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789!@#$%&*-_=+".utf16)
    var touched = 0
    for _ in 0..<20000 {
        let p = String(utf16CodeUnits: (0..<14).map { _ in pool.randomElement(using: &rng)! }, count: 14)
        guard p.contains(where: \.isNumber), p.contains(where: \.isUppercase), p.contains(where: \.isLowercase) else { continue }
        let r = Typist(model: model, layouts: layouts, start: .en); r.start(.en)
        for c in p.utf16 { if let k = r.keys[.en]![c] { r.press(k.code, shift: k.shift) } }
        r.enter()
        if r.field.string.dropLast() != p { touched += 1; if touched <= 6 { print("    пароль \(p) → \(r.field.string.dropLast())") } }
    }
    print("    случайных паролей изменено: \(touched) из 20000")
    check("случайные пароли изменены: \(touched) из ~20000", touched <= 20)
    do {
        let r = Typist(model: model, layouts: layouts, start: .en); r.start(.en)
        var log: [String] = []
        r.engine.onRejected = { log.append("−" + $0) }; r.engine.onAccepted = { log.append("+" + $0) }
        for c in [5, 4, 11, 2, 17, 45] as [UInt8] { _ = r.engine.key(c, shift: false, caps: false) }
        _ = r.engine.boundary(.space); _ = r.engine.manual(); _ = r.engine.manual()
        check("передумал — исключения нет", log.joined(separator: " ") + " \(r.engine.never.count)", "−ghbdtn +ghbdtn 0")
    }
    check("пароль не запоминается", Engine.learnable("qwErty") == nil && Engine.learnable("abc123") == nil && Engine.learnable("Привет,") == "привет")

    // — память: после сброса не остаётся ни одного нажатия
    t = typed("секретный текст", on: .ru, finish: false); t.engine.reset()
    check("сброс очищает память", t.engine.strokes.isEmpty)
    // — длинная строка без Enter: память ограничена, текст не портится
    let long = String(repeating: "сегодня мы идём гулять в парк и потом пьём кофе ", count: 60)
    t = typed(long, on: .en, finish: false)
    check("длинная строка", t.field.string, long)
    check("память ограничена", t.engine.strokes.count <= 260)
    // — раскладка «Русская» (не ПК): другие знаки препинания
    for s in ["привет, как дела?", "ёлка; дом: это всё!", "hello, world"] {
        check("раскладка «Русская»: \(s)", typed(s, on: .en, layouts: layoutsMac).field.string, s)
        check("раскладка «Русская»: \(s)", typed(s, on: .ru, layouts: layoutsMac).field.string, s)
    }
    endings()
    code()
    returned()
    rules()
    // — преобразования выделенного текста
    check("смена раскладки", TextTransform.swapLayout("ghbdtn? rfr ltkf&", layouts)?.text ?? "", "привет, как дела?")
    check("смена раскладки обратно", TextTransform.swapLayout("руддщ", layouts)?.text ?? "", "hello")
    for (a, b) in [("ghbвет", "привет"), ("приdtn", "привет"), ("ghbвет, как ltла?", "привет, как дела?"), ("руllo", "hello"), ("html-страница", nil), ("привет Figma", nil)] as [(String, String?)] {
        check("собрать «\(a)»", TextTransform.mend(a, Detector(model: model, layouts: layouts))?.text ?? "нет", b ?? "нет")
    }
    check("без букв менять нечего", TextTransform.swapLayout("123 +", layouts) == nil)
    check("регистр 1", TextTransform.cycleCase("привет мир"), "ПРИВЕТ МИР")
    check("регистр 2", TextTransform.cycleCase("ПРИВЕТ МИР"), "Привет Мир")
    check("регистр 3", TextTransform.cycleCase("Привет Мир"), "привет мир")
    check("транслит", TextTransform.transliterate("Щука ЩУКА объём") ?? "", "Shchuka SHCHUKA obyom")
    check("из транслита", TextTransform.transliterate("privet, kak dela") ?? "", "привет, как дела")
    print(failed == 0 ? "✓ сценарии: \(passed) проверок пройдено" : "✗ сценарии: провалено \(failed) из \(passed + failed)")
    if failed > 0 { exit(1) }
}

/// Хаос: случайные нажатия, стирания, отмены, смены раскладки. Экран и память движка обязаны совпадать всегда.
func fuzz(seconds: Double, seed: UInt64) {
    var g = LCG(s: seed)
    let words = ["привет", "ghbdtn", "hello", "руддщ", "z", "b", "yt", "Figma", "Ашпьф", "html-", "ПРивет", "here", "и", "дом,", "k.,jdm", "github.com", "2024", "сув", "\"", "(", "GHBDTN", "мы", "vs", "ктн", "нуууу"]
    let t0 = Date(); var steps = 0
    let t = Typist(model: model, layouts: layouts, start: .en)
    t.engine.snippets = ["сув": "С уважением,"]
    var fixes = 0, before = Lang.en
    func verify(_ what: String, typing: Bool = false) {
        steps += 1
        let e = t.engine
        // Правило программы: где нельзя вмешиваться, правок нет, а в терминале русских букв не появляется.
        let changed = t.corrections != fixes
        if typing, changed, e.mode == .manualOnly || e.mode == .off || (e.mode == .toLatinOnly && before == .en && e.lang == .ru) {
            print("✗ хаос (зерно \(seed), шаг \(steps), \(what)): правка вопреки правилу \(e.mode)"); exit(1)
        }
        fixes = t.corrections; before = e.lang
        let n = e.strokes.count
        let mem = e.strokes.map { layouts.char($0) }
        guard t.field.text.count >= n, Array(t.field.text.suffix(n)) == mem else {
            print("✗ хаос (зерно \(seed), шаг \(steps), \(what)): экран и память разошлись"); exit(1)
        }
    }
    while Date().timeIntervalSince(t0) < seconds {
        for _ in 0..<2000 {
            switch Int.random(in: 0..<100, using: &g) {
            case 0..<40:
                let w = words.randomElement(using: &g)!
                for c in w.utf16 {
                    guard let k = t.keys[.en]![c] ?? t.keys[.ru]![c] else { continue }
                    t.press(k.code, shift: k.shift); verify("клавиша", typing: true)
                }
            case 40..<55: t.press(UInt8([0, 1, 2, 5, 11, 12, 17, 18, 27, 30, 33, 39, 41, 43, 44, 45, 47].randomElement(using: &g)!), shift: Bool.random(using: &g)); verify("случайная", typing: true)
            case 55..<75: t.space(); verify("пробел", typing: true)
            case 75..<87: t.backspace(Int.random(in: 1...9, using: &g)); verify("стирание")
            case 87..<93: t.hotkey(); verify("отмена")
            case 93..<96: t.engine.layoutChanged(to: t.engine.lang.other, byUser: true); verify("раскладка")
            case 96..<98: t.enter(); verify("Enter", typing: true)
            default:
                t.engine.reset(caution: [0, 2, Engine.midWordCaution].randomElement(using: &g)!)
                t.engine.mode = [.full, .full, .full, .toLatinOnly, .manualOnly, .off].randomElement(using: &g)!
                if t.field.text.count > 4000 { t.field = Field() }; if t.engine.never.count > 40 { t.engine.never = [] }; verify("клик")
            }
        }
    }
    print("✓ хаос (зерно \(seed)): \(steps) шагов, экран всегда совпадал с памятью")
}

/// Время, которое движок добавляет к одному нажатию, в микросекундах.
func timing() -> (count: Int, median: Double, p99: Double, worst: Double) {
    let text = try! String(contentsOf: root.appendingPathComponent("exam/chat.txt"), encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }.joined(separator: " ")
    let t = Typist(model: model, layouts: layouts, start: .en)
    let clock = ContinuousClock()
    var ns: [Double] = []
    for round in 0..<30 {
        t.start(round % 2 == 0 ? .en : .ru)
        for c in text.utf16 {
            let l = Typist.script(c) ?? .ru
            guard c != 32, let k = t.keys[l]![c] else { ns.append(Double(clock.measure { _ = t.engine.boundary(.space) }.components.attoseconds) / 1e9); continue }
            ns.append(Double(clock.measure { _ = t.engine.key(k.code, shift: k.shift, caps: false) }.components.attoseconds) / 1e9)
        }
    }
    ns.sort()
    return (ns.count, ns[ns.count / 2] / 1000, ns[ns.count * 99 / 100] / 1000, ns.last! / 1000)
}
func speed() {
    let t = timing()
    print(String(format: "Скорость: %d нажатий, медиана %.2f мкс, 99 %% быстрее %.2f мкс, худшее %.1f мкс", t.count, t.median, t.p99, t.worst))
}

/// Случайные строчные буквы — пароли без цифр, ключи, шифровки. Сколько из них программа приняла за слово другого языка.
func random() {
    var g = LCG(s: 7)
    let letters = Array("abcdefghijklmnopqrstuvwxyz".utf16)
    var line = "Случайные строчные буквы, принятые за слово:"
    for n in [6, 8, 10, 12] {
        var bad = 0
        for _ in 0..<4000 {
            let p = (0..<n).map { _ in letters.randomElement(using: &g)! }
            let r = Typist(model: model, layouts: layouts, start: .en); r.start(.en)
            for c in p { let k = r.keys[.en]![c]!; r.press(k.code, shift: false) }
            r.space()
            if Array(r.field.text.dropLast()) != p { bad += 1 }
        }
        line += String(format: "  %d букв %.1f %%", n, Double(bad) / 40)
    }
    print(line)
}
