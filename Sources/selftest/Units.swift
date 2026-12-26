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

/// Человек меняет язык сам, сочетанием ⌘Space. `late` — сколько клавиш он успел нажать до уведомления о новой раскладке.
private func toggles() {
    /// Набирает `parts` по очереди, каждую букву клавишей её языка; между частями — ⌘Space.
    func story(_ parts: [String], late: Int = 0, on start: Lang, _ setup: (Typist) -> Void = { _ in }) -> Typist {
        let t = Typist(model: model, layouts: layouts, start: start)
        t.start(start); setup(t)
        for (i, p) in parts.enumerated() {
            if i > 0 { t.toggle(late: late) }
            for c in p { t.keys(String(c), Typist.script(c.utf16.first!) ?? .en) }
        }
        t.arrive()
        return t
    }
    func shown(_ t: Typist) -> String { "\(t.field.string)|\(t.engine.lang)" }
    // — 1: само нажатие ничего не меняет
    var t = typed("прив", on: .en, finish: false)
    t.engine.willSwitch()
    check("нажатие ⌘Space не стирает память", t.engine.strokes.count == 4)
    t.keys("ет ", .ru)
    check("языка не сменили — слово исправлено как обычно", shown(t), "привет |ru")
    // — 2: буквы, набранные до уведомления, переводятся безусловно, в том числе через пробел
    for late in 0...2 {
        check("перед словом, опоздание \(late)", shown(story(["поставил ", "xq "], late: late, on: .ru)), "поставил xq |en")
        check("через пробел, опоздание \(late)", shown(story(["поставил ", "a b "], late: late, on: .ru)), "поставил a b |en")
    }
    // — 3: слово начато не на том языке
    for (a, b) in [("g", "ithub "), ("gi", "thub "), ("git", "hub "), ("gith", "ub ")] {
        for late in 0...2 { check("\(a)⌘Space\(b), опоздание \(late)", shown(story(["поставил \(a)", b], late: late, on: .ru) ), "поставил github |en") }
    }
    check("слово из двух букв, затем ⌘Space", shown(story(["open не", " "], on: .en)), "open не |ru")
    for (a, b) in [("с", "егодня "), ("се", "годня "), ("сего", "дня ")] {
        for late in 0...2 { check("\(a)⌘Space\(b), опоздание \(late)", shown(story(["open \(a)", b], late: late, on: .en)), "open сегодня |ru") }
    }
    check("слово переведено, не дожидаясь пробела", story(["поставил gi", "thub"], on: .ru).field.string, "поставил github")
    check("часть слова после дефиса", story(["html-ст", "раница "], on: .en).field.string, "html-страница ")
    for s in ["z-нотации ", "PPP-настройки ", "F-клавиатура "] {
        let i = s.firstIndex(of: "-")!
        check("верная часть до дефиса: \(s)", story([String(s[...i]), String(s[s.index(after: i)...])], on: .en).field.string, s)
    }
    check("человек вернул язык: дальше слово не трогать", shown(story(["fcn", "tl.fcntl(fd, "], on: .en)), "fcntl.fcntl(fd, |en")
    check("слово через дефис целиком", story(["по-мо", "ему "], on: .en).field.string, "по-моему ")
    // — человек сменил язык намеренно
    for (a, b) in [("PDF", "ка"), ("Telegram", "ом"), ("github", "ом"), ("SQL", "ный"), ("html-", "страница")] {
        for late in 0...2 { check("смешанное \(a)\(b), опоздание \(late)", shown(story([a, b + " "], late: late, on: .en)), "\(a)\(b) |ru") }
    }
    // — Glyph ошибся: «fcn» → «аст», человек вернул английскую
    for late in 0...2 { check("fcn⌘Spacetl, опоздание \(late)", shown(story(["fcn", "tl "], late: late, on: .en)), "fcntl |en") }
    // — забыл сменить язык ещё раньше: сомнительные слова перед этим словом набраны не в той раскладке тоже
    for (a, b) in [("и п", "отом "), ("и по", "том "), ("и пот", "ом "), ("я д", "умаю ")] {
        for late in 0...2 { check("github \(a)⌘Space\(b), опоздание \(late)", shown(story(["github \(a)", b], late: late, on: .en)), "github \(a)\(b)|ru") }
    }
    check("сомнительное слово исправлено вместе со словом, после которого нажали", shown(story(["github и не", " "], late: 0, on: .en)), "github и не |ru")
    // — язык сменили сразу после короткого слова: человек спохватился, решают частоты
    for late in 0...2 {
        for (a, b) in [("docker b ", "потом "), ("docker d ", "папке "), ("docker b d ", "папке "), ("docker vs ", "поставили "), ("Vs ", "поставили "), ("docker b ", "redis ")] {
            let ru = [("b d", "и в"), ("Vs", "Мы"), ("vs", "мы"), (" b ", " и "), (" d ", " в ")].reduce(a) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            let t = Typist(model: model, layouts: layouts, start: .en); t.start(.en)
            t.keys(a, .en); t.toggle(late: late); t.keys(b, Typist.script(b.utf16.first!)!); t.arrive()
            check("спохватился после «\(a)», опоздание \(late)", t.field.string, ru + b)
        }
        check("спохватился после «in», опоздание \(late)", shown(story(["слово шт ", "text "], late: late, on: .ru)), "слово in text |en")
        // — слова, частые на своём языке, и верные длинные
        for w in ["a", "I", "of", "to", "is", "plan", "docker", "open it", "keys", "Vitamin C", "plan B"] {
            check("верное \(w)⌘Space, опоздание \(late)", shown(story(["\(w) ", "потом "], late: late, on: .en)), "\(w) потом |ru")
        }
        for w in ["я", "и", "в", "на", "это", "план", "3 шт", "мы"] {
            check("верное \(w)⌘Space, опоздание \(late)", shown(story(["\(w) ", "docker "], late: late, on: .ru)), "\(w) docker |en")
        }
        // — перед союзом предлогов не бывает: догадка отзывается
        for w in ["usb c", "plan b"] { check("\(w)⌘Space и, опоздание \(late)", shown(story(["\(w) ", "и потом "], late: late, on: .en)), "\(w) и потом |ru") }
    }
    // — язык включён прямо перед этим словом: оно набрано нарочно
    check("одна буква между двумя сменами языка", shown(story(["слово ", "c ", "потом "], on: .ru)), "слово c потом |ru")
    // — спохватился поздно: дальше в этой строке за раскладкой не следит. Сменил вовремя — следит
    for late in 0...2 {
        check("после опоздания «и» без ⌘Space, опоздание \(late)", shown(story(["поставил do", "cker b redis "], late: late, on: .ru)), "поставил docker и redis |en")
        check("после своевременной смены, опоздание \(late)", shown(story(["поставил ", "docker b redis "], late: late, on: .ru)), "поставил docker b redis |en")
        check("Vs⌘Space до пробела, опоздание \(late)", shown(story(["docker. Vs", " поставили "], late: late, on: .en)), "docker. Мы поставили |ru")
    }
    // — передумал и нажал ещё раз; отмена и память; правила программы
    check("после «b» туда и обратно", shown(story(["docker b ", "", "tools "], on: .en)), "docker b tools |en")
    check("«b» в исключениях", story(["docker b ", "потом "], on: .en) { $0.engine.never = ["b"] }.field.string, "docker b потом ")
    t = story(["docker b ", ""], on: .en); t.hotkey()
    check("⌥ отменяет и запоминает", "\(t.field.string)\(t.engine.never)", "docker b [\"b\"]")
    check("терминал: «b» остаётся", story(["cat b ", "потом "], on: .en) { $0.engine.mode = .toLatinOnly }.field.string.hasPrefix("cat b "))
    check("plan b, намеренно смешанное слово", shown(story(["plan b PDF", "ка "], on: .en)), "plan b PDFка |ru")
    t = story(["github и п", "", "отом "], on: .en)
    check("туда и обратно с сомнительным словом", shown(t), shown(story(["github и потом "], on: .en)))
    // — слова не из словаря: русская голова с латинским хвостом — не слово, длинный русский хвост — не окончание
    for (a, b, l) in [("cn", "ame ", Lang.en), ("lps", "tat ", .en), ("rx", "vt ", .en), ("гло", "ссарии ", .ru), ("гл", "оссарии ", .ru), ("за", "деплой ", .ru)] {
        for late in 0...2 { check("не из словаря \(a)⌘Space\(b), опоздание \(late)", shown(story([(l == .en ? "поставил " : "open ") + a, b], late: late, on: l.other)), "\(l == .en ? "поставил " : "open ")\(a)\(b)|\(l)") }
    }
    // — язык включил Glyph, а человек по памяти нажал ещё раз
    check("нажал в следующем слове", shown(story(["что т", "ы об этом "], on: .en)), "что ты об этом |ru")
    t = story(["привет"], on: .en); t.toggle(); t.keys(", как дела ", .ru)
    check("нажал перед запятой", shown(t), "привет, как дела |ru")
    check("нажал в слове с заглавной внутри", shown(story(["my iPhone and iPa", "d "], on: .ru)), "my iPhone and iPad |en")
    // — верное слово, ⌘Space и знак: язык сменили ради следующего слова. На русской раскладке «,» и «.» — те же клавиши, что «б» и «ю»
    let signs = [",", ".", ";", ":", "...", "'", "\"", "!", "?", ")"]
    for (words, l, next) in [(["ты", "не", "где", "всё", "да", "я", "и", "в", "у", "с", "а", "то", "мы", "к", "ну"], Lang.ru, "because "),
                             (["we", "is", "it", "a", "to", "not", "the", "all"], .en, "потому ")] {
        for w in words {
            for sign in signs {
                for late in 0...2 {
                    let t = Typist(model: model, layouts: layouts, start: l)
                    guard sign.utf16.allSatisfy({ t.keys[l.other]![$0] != nil }) else { continue }
                    t.start(l)
                    let before = l == .ru ? "он сказал это " : "he said that "
                    t.keys(before + w, l); t.toggle(late: late); t.keys(sign + " " + next, l.other); t.arrive()
                    check("верное \(w)⌘Space\(sign), опоздание \(late)", shown(t), "\(before)\(w)\(sign) \(next)|\(l.other)")
                }
            }
        }
    }
    for late in 0...2 {
        for sign in [",", ".", "..."] { check("пшерги⌘Space\(sign), опоздание \(late)", shown(story(["поставил github", sign + " "], late: late, on: .ru) { $0.engine.autoSwitch = true }), "поставил github\(sign) |en") }
    }
    check("после знака пошли буквы: don't", shown(story(["поставил don", "'t "], on: .ru)), "поставил don't |en")
    t = story(["до"], on: .ru) { $0.engine.autoSwitch = false }
    t.toggle(late: 1); t.keys("v ", .en)
    check("автоисправление выключено: правок нет", "\(t.field.string)\(t.corrections)", "дом 0")
    // — 4: второе нажатие в том же слове — приказ
    t = story(["поставил githu", "b"], on: .ru)
    check("повторное нажатие: язык возвращён", shown(t), "поставил github|en")
    t.toggle(); let ordered = t.field.string; t.keys("ом", .ru)
    check("второе нажатие — приказ", shown(t), "\(ordered)ом|ru")
    t.space(); check("приказ держится до конца слова", shown(t), "\(ordered)ом |ru")
    for late in 0...2 { check("приказ, а слово кончилось раньше уведомления, опоздание \(late)", shown(story(["Л", "s", "п "], late: late, on: .ru)), "Лsп |ru") }
    // — 5: A→B→A без букв между ними
    for bounced in ["я ", "я ду", "я дума", "поставил gi", "привет ", "Кшиштоф ка"] {
        let rest = bounced.hasPrefix("я") ? "маю " : "thub "
        for start in [Lang.en, .ru] {
            let plain = story([bounced + rest], on: start), twice = story([bounced, "", rest], on: start)
            check("туда и обратно: \(bounced)|\(rest) с \(start)", shown(twice), shown(plain))
        }
    }
    // — 6: язык сменили сразу после слова, которое Glyph исправил: осторожности не прибавилось
    for (fixed, l) in [("github ", Lang.ru), ("привет ", .en)] {
        var differs = 0
        for w in dictionary(l, rank: 3, 3...6).prefix(4000) {
            let s = String(utf16CodeUnits: w, count: w.count) + " "
            if story([fixed, s], on: l).field.string != fixed + s { differs += 1 }
        }
        check("после исправленного «\(fixed)» верное слово цело: испорчено \(differs)", differs == 0)
    }
    t = story(["привет ", "yt "], on: .en)
    check("после исправленного слова следующее судится без лишней осторожности", shown(t), "привет не |ru")
    // — только по клавише: ни одной правки
    t = story(["поставил gi", "thub "], late: 2, on: .ru) { $0.engine.mode = .manualOnly }
    check("только по клавише: правок нет", t.field.string.hasPrefix("поставил пш"))
    // — терминал: русских букв само не появляется, латиница возвращается
    check("терминал: git", story(["gi", "t "], late: 1, on: .ru) { $0.engine.mode = .toLatinOnly }.field.string, "git ")
    check("терминал: латиница неприкосновенна", story(["gh", "bdtn "], late: 1, on: .en) { $0.engine.mode = .toLatinOnly }.field.string.hasPrefix("gh"))
}

/// Короткие служебные слова между словами другого языка.
private func links() {
    // — вслепую, с любой раскладки: язык по ходу фразы меняет только Glyph
    for s in ["используем react и redis и docker для сборки", "мы ставим docker и redis, postgres и nginx на сервер", "перенеси layout в settings и header на dashboard",
              "the слово in текст on экран at работа", "i think окно of дом to улица",
              "файл из figma в photoshop с layers и masks", "backend на python с redis и у frontend на react",
              "говорим docker о kubernetes, react а angular", "ставим docker и, если надо, redis"] {
        for l in [Lang.en, .ru] { check("между словами, начиная с \(l): \(s)", typed("\(s) ", on: l, finish: false).field.string, "\(s) ") }
    }
    // — «vue» и «мгу» — одни клавиши: строчными это «vue», заглавными — «МГУ»
    for l in [Lang.en, .ru] { check("vue после «и», начиная с \(l)", typed("используем react и vue и docker для сборки ", on: l, finish: false).field.string, "используем react и vue и docker для сборки ") }
    // — русского в строке ещё не было: слово исправляется, если английскую включил Glyph, и остаётся, если человек
    for (s, kept) in [("github в chrome и firefox на linux ", "github d chrome b firefox на linux "), ("api и sdk для windows и linux ", "api b sdk для windows и linux "),
                      ("docker к kubernetes от google по api ", "docker r kubernetes от google по api "), ("the settings и the layout ", "the settings b the layout ")] {
        check("английскую включил Glyph: \(s)", typed(s, on: .ru, finish: false).field.string, s)
        check("английскую включил человек: \(s)", typed(s, on: .en, finish: false).field.string, kept)
    }
    // — задним числом меняется только слово вплотную перед исправленным
    check("vitamin c не вплотную", typed("vitamin c tablets потом ", on: .en, finish: false).field.string, "vitamin c tablets потом ")
    // — язык включил человек: набранное верно
    for s in ["plan b ", "vitamin c ", "usb c ", "vitamin c, usb c and plan b "] { check("английскую включил человек: \(s)", typed(s, on: .en, finish: false).field.string, s) }
    for s in ["3 шт ", "ща приду ", "купил 3 шт ", "я ща приду "] { check("русскую включил человек: \(s)", typed(s, on: .ru, finish: false).field.string, s) }
    for s in ["сначала plan b ", "купи vitamin c ", "кабель usb c и plan b ", "open 3 шт ", "please open ща приду "] {
        for l in [Lang.en, .ru] {
            let t = Typist(model: model, layouts: layouts, start: l); t.start(l)
            _ = t.type(s, switching: true, finish: false)
            check("человек сам меняет язык, начиная с \(l): \(s)", t.field.string, s)
        }
    }
    // — русский вслепую с английской: английского в строке нет, «шт» и «ща» не трогать
    for s in ["купил 3 шт ", "потом ща приду "] { check("русская строка: \(s)", typed(s, on: .en, finish: false).field.string, s) }
    // — в программе уведомление о раскладке, которую включил сам Glyph, приходит без нажатия ⌘Space, но тоже «от человека»
    var t = typed("используем react", on: .en, finish: false)
    t.engine.layoutChanged(to: .en, byUser: true); t.space(); t.engine.layoutChanged(to: .en, byUser: true); _ = t.type("и ", switching: false, finish: false)
    check("эхо своей смены раскладки", t.field.string, "используем react и ")
    // — человек нажал ⌘Space, а Glyph успел включить тот же язык раньше уведомления: это выбор человека
    t = typed("используем react", on: .en, finish: false)
    t.engine.willSwitch(); t.engine.layoutChanged(to: .en, byUser: true); t.space(); _ = t.type("b ", switching: false, finish: false)
    check("человек выбрал тот же язык", t.field.string, "используем react b ")
    // — Glyph взял правку назад: раскладка снова та, что включил человек
    t = typed("open fcntl b ", on: .en, finish: false)
    check("после взятой назад правки", t.field.string, "open fcntl b ")
    // — ⌥ отменяет, возвращает и запоминает, как любую другую правку
    for (s, raw) in [("используем react и ", "используем react b "), ("the слово in ", "the слово шт ")] {
        t = typed(s, on: .en, finish: false); let l = t.engine.lang
        t.hotkey(); check("⌥ отменяет: \(s)", "\(t.field.string)\(t.engine.lang)", "\(raw)\(l.other)")
        check("⌥ запоминает: \(s)", t.engine.never == [raw.split(separator: " ").last.map(String.init)!])
        t.hotkey(); check("⌥ возвращает: \(s)", "\(t.field.string)\(t.engine.lang)", "\(s)\(l)")
    }
    // — где вмешиваться нельзя
    check("только по клавише", typed("react и ", on: .ru, { $0.engine.mode = .manualOnly }, finish: false).field.string, "куфсе и ")
    check("терминал: русских букв не прибавилось", typed("cat b ", on: .ru, { $0.engine.mode = .toLatinOnly }, finish: false).field.string, "cat b ")
}

/// Одиночная заглавная буква: в начале предложения она обычна, посреди него задумана.
private func capitals() {
    for s in ["мы ставим docker. Я потом проверю ", "лежит в Figma. В ней макет ", "купил MacBook. У меня такой ", "это про Windows! К концу дня ", "открой Notion? С ним проще ",
              "он сказал \"ok docker.\" И ушёл ", "он сказал ok. I think so. A good day "] {
        for l in [Lang.en, .ru] { check("начало предложения, начиная с \(l): \(s)", typed(s, on: l, finish: false).field.string, s) }
    }
    for s in ["купи Vitamin C и plan B потом ", "возьми Vitamin C потом "] { for l in [Lang.en, .ru] { check("заглавная посреди строки, начиная с \(l): \(s)", typed(s, on: l, finish: false).field.string, s) } }
    for s in ["open Windows. C drive is full ", "Read this. B side is better "] { check("английскую включил человек: \(s)", typed(s, on: .en, finish: false).field.string, s) }
    // — слово на «б»: запятая перед английским словом хуже
    for l in [Lang.en, .ru] { check("беру, начиная с \(l)", typed("новый iPhone беру завтра ", on: l, finish: false).field.string, "новый iPhone беру завтра ") }
    for w in ["IKEA", "FigJam", "IELTS", "TOEFL", "Trello", "Revolut"] { check("название \(w)", typed("вот \(w) который ", on: .ru, finish: false).field.string, "вот \(w) который ") }
}

/// Технические и короткие английские слова, набранные в русской раскладке внутри русской фразы.
private func terms() {
    for w in ["csv", "dns", "key", "we", "bot", "tmux", "vps", "vue"] {
        for sign in ["", ",", "."] {
            let s = "вот \(w)\(sign) который нужен "
            check("английское слово вслепую: \(w)\(sign)", typed(s, on: .ru, finish: false).field.string, s)
            let right = Typist(model: model, layouts: layouts, start: .ru); right.start(.ru)
            _ = right.type(s, switching: true, finish: false)
            check("английское слово, язык меняет человек: \(w)\(sign)", right.field.string, s)
        }
    }
    // — перечисление: перед словом Glyph уже исправил другое и сам сменил язык
    for (before, w) in [("открой dns и ", "csv"), ("ставим docker и ", "git")] {
        for sign in ["", ",", "."] {
            for l in [Lang.en, .ru] {
                for s in ["\(before)\(w)\(sign) ", "\(before)\(w)\(sign) потом "] { check("перечисление, начиная с \(l): \(s)", typed(s, on: l, finish: false).field.string, s) }
            }
        }
    }
    // — те же клавиши, но живое русское слово или сокращение
    for w in ["МГУ", "еды", "учу", "луны", "ндс", "гост", "НДС", "ГОСТ", "ЦУ", "ИН", "РК"] {
        for sign in ["", ",", "."] {
            let s = "вот \(w)\(sign) который нужен "
            check("русское слово верно: \(w)\(sign)", typed(s, on: .ru, finish: false).field.string, s)
        }
    }
}

/// Сокращения заглавными: английские, набранные в русской раскладке, исправляются, русские не портятся.
private func abbreviations() {
    for w in ["WLAN", "APFS", "DHCP", "RSA", "MDM", "USB", "URL"] {
        check("сокращение \(w) вслепую", typed("\(w) ", on: .ru, finish: false).field.string, "\(w) ")
        check("сокращение \(w) верно", typed("\(w) ", on: .en, finish: false).field.string, "\(w) ")
    }
    let ru = "НДС МВД ВВП ГОСТ СНИЛС ОСАГО ФИО ИНН КПП ОГРН РЖД ФСБ СМИ ВУЗ ЗАГС ООО ОАО ЗАО ПАО НКО МФЦ ЖКХ МЧС МИД ФНС ФМС ФСО ФСИН СССР РФ США ЕС ООН НАТО СНГ ВТО ДТП ГИБДД ГАИ ПДД ДПС КАСКО ЕГЭ ОГЭ ГИА МГУ СПБГУ МГИМО ВШЭ РАН НИИ КБ ТЗ ТЭЦ АЭС ГЭС ЛЭП АЗС НДФЛ ЕСН ПФР ФОМС ОМС ДМС МРОТ ЦБ РБК ВТБ ТАСС РИА НТВ ТНТ СТС ОРТ МХАТ ГУМ ЦУМ ВДНХ МКАД ТТК КАД ЕКАД ЦКАД БАМ КАМАЗ ВАЗ ГАЗ УАЗ ЗИЛ МАЗ ТВ СМС ПО ОС ЦП ОЗУ ПЗУ ЭВМ АТС СУБД САПР АСУ УЗИ МРТ КТ ЭКГ ВИЧ СПИД ОРВИ ОРЗ ДНК РНК ПЦР БЦЖ АКДС ЧП ЧС ИП ГК УК ТК КОАП ГПК УПК СК ЕГРЮЛ ЕГРН БТИ ЖЭК ТСЖ СНТ ДНТ ИЖС"
    for w in ru.split(separator: " ") { check("русское сокращение \(w)", typed("это \(w) ", on: .ru, finish: false).field.string, "это \(w) ") }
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
    toggles()
    links()
    capitals()
    abbreviations()
    terms()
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
        if typing, changed, e.mode == .manualOnly || e.mode == .off || (e.mode == .toLatinOnly && before == .en && t.decided == .ru) {
            print("✗ хаос (зерно \(seed), шаг \(steps), \(what)): правка вопреки правилу \(e.mode)"); exit(1)
        }
        fixes = t.corrections; before = e.lang
        if t.breaches > 0 { print("✗ хаос (зерно \(seed), шаг \(steps), \(what)): правка вопреки правилу \(e.mode)"); exit(1) }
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
            case 93: t.toggle(); verify("раскладка", typing: true)
            case 94: t.toggle(late: Int.random(in: 1...4, using: &g)); verify("раскладка с задержкой", typing: true)
                if Bool.random(using: &g) { for _ in 0...Int.random(in: 0...2, using: &g) { t.press([43, 47, 41, 39, 44].randomElement(using: &g)!, shift: Bool.random(using: &g)); verify("знак после смены", typing: true) } }
            case 95: t.toggle(late: Int.random(in: 0...2, using: &g)); verify("повторная смена", typing: true); t.toggle(late: Int.random(in: 0...2, using: &g)); verify("повторная смена", typing: true)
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
