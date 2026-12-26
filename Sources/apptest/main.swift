// Проверка в настоящих программах. Запускает их отдельные копии: ваши окна и вкладки не участвуют.
//   apptest [installed] [selection|hard] <brave|chrome|textedit|terminal>…
//   apptest keys   — без окон и нажатий: сама сверка клавиш замечает потерю, повтор и перестановку
// installed — исправляет установленный «Glyph», а не код из этой утилиты. selection — в браузерах только выделенный текст, 5 раз подряд.
// hard — четыре длинных абзаца из exam/hard.txt, быстрый набор: потерянные клавиши и неверные слова отдельно. На все программы не больше 5 минут.
//
// Предохранитель: последним в цепочке стоит второй перехват. Он гасит каждое тестовое нажатие, если его получатель — не запущенная копия.
import AppKit
import ApplicationServices
import Carbon
import Core
import Input

setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
let installed = args.contains("installed"); args.removeAll { $0 == "installed" }
let onlySelection = args.contains("selection"); args.removeAll { $0 == "selection" }
let onlyHard = args.contains("hard"); args.removeAll { $0 == "hard" }
let testMark: Int64 = 0x5445_5354
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let switcher = LayoutSwitcher()
guard let layouts = switcher.pair, let startLang = switcher.current else { print("нет раскладок"); exit(2) }
let keysOf: [Lang: [UInt16: Stroke]] = [.en: layouts[.en].strokes(lang: .en), .ru: layouts[.ru].strokes(lang: .ru)]

// MARK: Сверка клавиш

/// Язык, на котором задуман каждый знак: его определяет первая буква слова.
func intents(_ u: [UInt16], from start: Lang) -> [Lang] {
    var intent = start
    return u.indices.map { i in
        if i == 0 || u[i - 1] == 32 { intent = u[i...].prefix { $0 != 32 }.lazy.compactMap { LanguageModel.letter($0, .en) != 0 ? Lang.en : LanguageModel.letter($0, .ru) != 0 ? .ru : nil }.first ?? intent }
        return intent
    }
}
/// Клавиши, которыми набирают текст. nil — какого-то знака нет на клавиатуре.
func codes(_ s: String) -> [UInt8]? {
    let u = Array(s.utf16), langs = intents(u, from: .ru), k = u.indices.compactMap { u[$0] == 32 ? 49 : keysOf[langs[$0]]![u[$0]]?.code }
    return k.count == u.count ? k : nil
}
struct KeyDiff { var lost = 0, extra = 0, swapped = 0, other = 0, places: [String] = []; var total: Int { lost + extra + swapped + other } }
/// Сравнивает нажатые клавиши с полученным текстом. Раскладка не важна: знак подходит клавише, если она даёт его хотя бы в одной.
func compare(_ keys: [UInt8], _ got: String) -> KeyDiff {
    let g = got.utf16.map { $0 == 0xA0 ? 32 : $0 }, n = keys.count, m = g.count
    func same(_ i: Int, _ j: Int) -> Bool {
        keys[i] == 49 ? g[j] == 32 : [Lang.en, .ru].contains { l in [false, true].contains { layouts[l].char(keys[i], shift: $0, caps: false) == g[j] } }
    }
    // Расстояние с перестановкой соседних, затем обратный проход: где что случилось.
    var d = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
    for i in 0...n { d[i][0] = i }
    for j in 0...m { d[0][j] = j }
    func swapped(_ i: Int, _ j: Int) -> Bool { i > 1 && j > 1 && keys[i - 1] != keys[i - 2] && same(i - 1, j - 2) && same(i - 2, j - 1) }
    if n > 0, m > 0 {
        for i in 1...n { for j in 1...m {
            d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (same(i - 1, j - 1) ? 0 : 1), swapped(i, j) ? d[i - 2][j - 2] + 1 : .max)
        } }
    }
    var r = KeyDiff(), i = n, j = m
    func note(_ what: String) { r.places.append("\(what) у клавиши \(i): …\(String(decoding: g[max(0, j - 12)..<min(m, j + 6)], as: UTF16.self))…") }
    while i > 0 || j > 0 {
        if i > 0, j > 0, same(i - 1, j - 1), d[i][j] == d[i - 1][j - 1] { i -= 1; j -= 1 }
        else if swapped(i, j), d[i][j] == d[i - 2][j - 2] + 1 { r.swapped += 1; note("переставлено"); i -= 2; j -= 2 }
        else if i > 0, d[i][j] == d[i - 1][j] + 1 { r.lost += 1; note("потеряно"); i -= 1 }
        else if j > 0, d[i][j] == d[i][j - 1] + 1 { r.extra += 1; note("лишнее"); j -= 1 }
        else { r.other += 1; note("не та клавиша"); i -= 1; j -= 1 }
    }
    r.places.reverse()
    return r
}
/// Проверка самой сверки. Ни окон, ни нажатий, ни перехвата.
func checkCompare() -> Never {
    var bad = 0
    let text = "Мы любим docker, и объект в Figma. ", keys = codes(text)!
    for (name, got, want) in [
        ("всё верно", text, [0, 0, 0, 0]), ("слова в чужой раскладке", "Vs k.,bv docker, b j,]trn d Figma. ", [0, 0, 0, 0]),
        ("потеряна буква", "Мы любм docker, и объект в Figma. ", [1, 0, 0, 0]), ("потеряна буква в чужой раскладке", "Vs k.,v docker, и объект в Figma. ", [1, 0, 0, 0]),
        ("потерян пробел", "Мы любимdocker, и объект в Figma. ", [1, 0, 0, 0]), ("буква удвоена", "Мы любим dockker, и объект в Figma. ", [0, 1, 0, 0]),
        ("переставлены", "Мы любим dokcer, и объект в Figma. ", [0, 0, 1, 0]), ("чужая буква", "Мы любим dockar, и объект в Figma. ", [0, 0, 0, 1]),
        ("потерян конец", "Мы любим docker, и объект в Fig", [4, 0, 0, 0]), ("пусто", "", [keys.count, 0, 0, 0])] {
        let d = compare(keys, got), r = [d.lost, d.extra, d.swapped, d.other]
        if r != want { bad += 1 }
        print("\(r == want ? "✓" : "✗") \(name): потеряно, лишних, переставлено, не те = \(r)\(r == want ? "" : ", ожидалось \(want)") \(d.places.first ?? "")")
    }
    let picked = hardTexts()
    if picked.count != 4 { bad += 1 }
    print("\(picked.count == 4 ? "✓" : "✗") абзацев для hard: \(picked.count), знаков \(picked.map(\.count))")
    print(bad == 0 ? "✓ сверка клавиш верна" : "✗ сверка клавиш: провалено \(bad)"); exit(bad == 0 ? 0 : 1)
}
/// Четыре самых длинных абзаца, но не длиннее 500 знаков: иначе три программы не уложатся в пять минут.
func hardTexts() -> [String] {
    let all = try! String(contentsOf: root.appendingPathComponent("exam/hard.txt"), encoding: .utf8).split(separator: "\n").map { "\($0) " }
    return Array(all.filter { $0.count <= 500 && codes($0) != nil }.sorted { $0.count > $1.count }.prefix(4))
}
if args == ["keys"] { checkCompare() }

let work = FileManager.default.temporaryDirectory.appendingPathComponent("tumbler-apptest-\(getpid())")
try! FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

final class Guard {
    var port: CFMachPort!, allowed: pid_t = -2, blocked = 0, passed = 0, foreign = 0
    func start() -> Bool {
        let mask: CGEventMask = 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue | 1 << CGEventType.flagsChanged.rawValue
        port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, e, info in
            let g = Unmanaged<Guard>.fromOpaque(info!).takeUnretainedValue(), mark = e.getIntegerValueField(.eventSourceUserData)
            guard mark == testMark || KeyboardTap.isOwn(mark) else { if type == .keyDown { g.foreign += 1 }; return Unmanaged.passUnretained(e) }
            if e.getIntegerValueField(.eventTargetUnixProcessID) == Int64(g.allowed) { g.passed += 1; return Unmanaged.passUnretained(e) }
            // Проверка ещё не печатает: это «Glyph» исправляет текст самого пользователя, мешать нельзя.
            if KeyboardTap.isOwn(mark), g.allowed == -2 { return Unmanaged.passUnretained(e) }
            g.blocked += 1
            return nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let port else { return false }
        let t = Thread { CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes); CFRunLoopRun() }
        t.qualityOfService = .userInteractive; t.start(); return true
    }
}
let safety = Guard()
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
let previous = NSWorkspace.shared.frontmostApplication
var current: NSRunningApplication?, server: Process?, tap: KeyboardTap?, failures = 0
/// Программы, проверка которых ещё не дошла до конца. Что осталось здесь к выходу, то не проверено.
var pending = args
let deadline = onlyHard ? Date().addingTimeInterval(285) : .distantFuture

func finish(_ code: Int32, _ why: String) -> Never {
    safety.allowed = -2
    tap?.stop(); current?.forceTerminate(); server?.terminate()
    switcher.select(startLang); previous?.activate(); pump(0.3)
    try? FileManager.default.removeItem(at: work)
    print("\(why)\(pending.isEmpty ? "" : "; ✗ НЕ ПРОВЕРЕНО: \(pending.joined(separator: ", "))")  [в тестовые копии \(safety.passed), погашено \(safety.blocked)]"); exit(code)
}
struct Stop: Error { let why: String }

let source = CGEventSource(stateID: .privateState)
func send(_ code: Int, _ flags: CGEventFlags = [], type: CGEventType? = nil) {
    guard CGEvent.tapIsEnabled(tap: safety.port) else { finish(3, "✗ предохранитель выключился, остановлено") }
    for down in type == nil ? [true, false] : [true] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)!
        if let type { e.type = type }
        e.flags = flags; e.setIntegerValueField(.eventSourceUserData, value: testMark); e.post(tap: .cgSessionEventTap)
    }
}
func checkpoint() throws {
    if Date() > deadline { throw Stop(why: "вышло время") }
    if safety.foreign > 0 { throw Stop(why: "вы что-то нажали") }
    if NSWorkspace.shared.frontmostApplication?.processIdentifier != safety.allowed { throw Stop(why: "окно потеряло фокус") }
    // Программа впереди и программа, куда идут клавиши, — не всегда одно и то же: однажды пять букв ушли в чужой терминал.
    var v: CFTypeRef?, pid: pid_t = -1
    if AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &v) == .success, let v { AXUIElementGetPid(v as! AXUIElement, &pid) }
    if pid != safety.allowed { throw Stop(why: "клавиши идут не в тестовое окно") }
}
func waitIdle() -> Bool {
    let end = min(deadline, Date().addingTimeInterval(120))
    while CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 6 || IsSecureEventInputEnabled() { if Date() > end { return false }; pump(0.3) }
    safety.foreign = 0; return true
}
/// Набирает так, как набрал бы человек, забывший переключить раскладку.
func type(_ s: String, on start: Lang, delay: Double = 0.025) throws {
    // Для установленной программы это смена раскладки пользователем, поэтому и здесь сообщаем о ней так же.
    let changed = switcher.current != start
    switcher.select(start); if let t = tap, changed { t.perform { t.layoutChanged(to: start, byUser: true) } }
    pump(0.5)
    var intent = Lang.ru; let u = Array(s.utf16)
    for i in 0..<u.count {
        try checkpoint()
        if i == 0 || u[i - 1] == 32 { for c in u[i...].prefix(while: { $0 != 32 }) { if LanguageModel.letter(c, .en) != 0 { intent = .en; break }; if LanguageModel.letter(c, .ru) != 0 { intent = .ru; break } } }
        if u[i] == 32 { send(49) } else { let k = keysOf[intent]![u[i]]!; send(Int(k.code), k.shift ? .maskShift : []) }
        pump(delay)
    }
    pump(0.6); try checkpoint()
}
func option() throws { send(58, .maskAlternate, type: .flagsChanged); send(58, [], type: .flagsChanged); pump(1.0); try checkpoint() }
func expect(_ what: String, _ got: String, _ want: String) {
    let g = got.replacingOccurrences(of: "\u{a0}", with: " "); if g != want { failures += 1 }
    print("\(g == want ? "✓" : "✗") \(what): \(g == want ? g.debugDescription : "получено \(g.debugDescription), ожидалось \(want.debugDescription)")")
}

// MARK: Запуск копий

func launch(_ url: URL, args: [String] = [], open files: [URL] = []) throws -> NSRunningApplication {
    let c = NSWorkspace.OpenConfiguration(); c.createsNewApplicationInstance = true; c.arguments = args; c.activates = true; c.addsToRecentItems = false
    var r: NSRunningApplication?, done = false
    let h: (NSRunningApplication?, Error?) -> Void = { a, _ in DispatchQueue.main.async { r = a; done = true } }
    if files.isEmpty { NSWorkspace.shared.openApplication(at: url, configuration: c, completionHandler: h) } else { NSWorkspace.shared.open(files, withApplicationAt: url, configuration: c, completionHandler: h) }
    let end = Date().addingTimeInterval(20); while !done, Date() < end { pump(0.1) }
    guard let r else { throw Stop(why: "не запустилась") }
    // Только новая копия: в уже открытую программу печатать нельзя.
    guard let started = r.launchDate, Date().timeIntervalSince(started) < 30, !before.contains(r.processIdentifier) else { throw Stop(why: "не удалось открыть отдельную копию") }
    current = r; safety.allowed = r.processIdentifier
    return r
}
var before: Set<pid_t> = []
func focused(_ pid: pid_t) -> String {
    var e: CFTypeRef?, v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute as CFString, &e) == .success, let e else { return "<нет поля>" }
    AXUIElementCopyAttributeValue(e as! AXUIElement, kAXValueAttribute as CFString, &v); return v as? String ?? "<нет текста>"
}
func front(_ a: NSRunningApplication) throws {
    let end = Date().addingTimeInterval(8)
    while NSWorkspace.shared.frontmostApplication?.processIdentifier != a.processIdentifier { if Date() > end { throw Stop(why: "не вышла на передний план") }; a.activate(); pump(0.3) }
    pump(1.2); safety.foreign = 0
}

/// Физическое нажатие: идёт с уровня оборудования, без готовой буквы, её поставит раскладка.
func hid(_ code: Int, _ down: Bool, _ flags: CGEventFlags = [], type: CGEventType? = nil) {
    guard CGEvent.tapIsEnabled(tap: safety.port) else { finish(3, "предохранитель выключился") }
    let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)!
    if let type { e.type = type }
    e.flags = flags; e.setIntegerValueField(.eventSourceUserData, value: testMark); e.post(tap: .cghidEventTap)
}
/// Настоящее сочетание смены языка: раскладку меняет macOS, а не проверка.
func cmdSpace() {
    hid(55, true, .maskCommand, type: .flagsChanged); pump(0.02); hid(49, true, .maskCommand); pump(0.03)
    hid(49, false, .maskCommand); pump(0.01); hid(55, false, [], type: .flagsChanged)
}
/// Набирает «как человек»: клавиши перекрываются, букву ставит раскладка. `manual` — перед словом другого языка жмёт ⌘Space,
/// `slip` — жмёт его, только когда набрал столько букв этого слова. `wait` — пауза после ⌘Space.
/// `look` — смотрит на экран: не жмёт ⌘Space, если нужный язык уже включён, а двойную букву набирает двумя нажатиями.
func human(_ s: String, on start: Lang, gap: Double = 0.06, manual: Bool = false, slip: Int = 0, wait: Double = 0, look: Bool = false) throws {
    switcher.select(start); pump(0.6)
    var intent = start, last = -1, left = -1; let u = Array(s.utf16), langs = intents(u, from: start)
    func lift() { if last >= 0 { hid(last, false); last = -1 } }
    for i in 0..<u.count {
        try checkpoint()
        if i == 0 || u[i - 1] == 32 {
            let l = langs[i]
            if l != intent { if slip > 0 { left = slip } else if manual { lift(); cmdSpace(); pump(wait) } }
            intent = l
        }
        if left == 0, !look || switcher.current != intent { lift(); cmdSpace(); pump(wait) }
        left -= left >= 0 ? 1 : 0
        let k = u[i] == 32 ? nil : keysOf[intent]![u[i]]!, code = k.map { Int($0.code) } ?? 49
        if look, last == code { lift() }
        hid(code, true, k?.shift == true ? .maskShift : []); pump(gap * 0.4)
        if last != code { lift() }
        last = code; pump(gap * 0.6)
    }
    lift(); pump(0.8); try checkpoint()
}

/// Длинный текст быстрым набором. Норма — ни одной потерянной клавиши; неверные слова показаны отдельно, на код выхода они не влияют.
/// В соседних программах способы меняются местами, чтобы каждая скорость прошла и вслепую, и с опоздавшим ⌘Space.
func hard(_ name: String, _ shift: Int, clear: () throws -> Void, _ value: (Int) -> String) throws {
    for (n, s) in hardTexts().enumerated() {
        let gap = [0.06, 0.03, 0.015, 0.015][n], late = (n + shift) % 2 == 1
        try clear()
        try human(s, on: intents(Array(s.utf16), from: .ru)[0], gap: gap, slip: late ? 2 + n % 3 : 0, look: true)
        // Под нагрузкой хвост доходит не сразу.
        var got = value(n), quiet = Date()
        let end = Date().addingTimeInterval(8)
        while Date() < end, Date().timeIntervalSince(quiet) < 1 { pump(0.1); try checkpoint(); let v = value(n); if v != got { got = v; quiet = Date() } }
        got = got.replacingOccurrences(of: "\u{a0}", with: " ")
        let keys = codes(s)!, d = compare(keys, got)
        if d.total > 0 { failures += 1 }
        print("\(d.total == 0 ? "✓" : "✗") \(name), \(Int(gap * 1000)) мс, \(late ? "опоздавший ⌘Space" : "вслепую"): клавиш \(keys.count), потеряно \(d.lost), лишних \(d.extra), переставлено \(d.swapped), не те \(d.other)")
        d.places.prefix(5).forEach { print("    " + $0) }
        let a = s.split(separator: " "), b = got.split(separator: " "), wrong = zip(a, b).filter { $0 != $1 }
        print("  неверных слов \(wrong.count + abs(a.count - b.count)) из \(a.count)\(wrong.isEmpty ? "" : ": " + wrong.prefix(12).map { "\($0) → \($1)" }.joined(separator: " | "))")
    }
}

func browser(_ name: String, _ path: String) throws {
    let out = work.appendingPathComponent("value.txt"); try? FileManager.default.removeItem(at: out)
    // Сервер отвечает параллельно: браузер держит и пустые соединения, а на них обычный HTTPServer замирает. Номер — чтобы старый текст не затёр новый.
    let py = work.appendingPathComponent("s.py"), port = 47000 + Int(getpid() % 900)
    try! """
    import http.server,sys,threading
    L=threading.Lock();last=0
    P='''<meta charset=utf-8><title>Проверка Glyph</title><h3>Проверка Glyph, несколько секунд</h3><textarea id=t autofocus rows=4 cols=50></textarea><script>
    let n=0;const say=v=>fetch('/'+(++n),{method:'POST',body:v});t.oninput=()=>say(t.value);onkeydown=e=>{if(e.code=='F19'){t.value='';t.focus();t.oninput()}if(e.code=='F18'){t.select()}};t.focus();say('готово')</script>'''.encode()
    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(s): s.send_response(200);s.send_header('Content-Type','text/html');s.end_headers();s.wfile.write(P)
        def do_POST(s):
            global last
            d=s.rfile.read(int(s.headers['Content-Length']));k=int(s.path[1:])
            with L:
                if k>last: last=k;open(sys.argv[2],'wb').write(d)
            s.send_response(204);s.end_headers()
        def log_message(s,*a): pass
    http.server.ThreadingHTTPServer(('127.0.0.1',int(sys.argv[1])),H).serve_forever()
    """.write(to: py, atomically: true, encoding: .utf8)
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/python3"); p.arguments = ["-I", "-X", "utf8", py.path, "\(port)", out.path]; try p.run(); server = p; pump(0.8)
    func value() -> String { (try? String(contentsOf: out, encoding: .utf8)) ?? "<нет>" }
    let a = try launch(URL(fileURLWithPath: path), args: ["--user-data-dir=\(work.path)/profile", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", "--app=http://127.0.0.1:\(port)/"])
    let end = Date().addingTimeInterval(15); while value() != "готово" { if Date() > end { throw Stop(why: "страница не открылась") }; pump(0.2) }
    try front(a)
    func clear() { send(80); pump(0.3) }
    if onlyHard { try hard(name, name == "Brave" ? 1 : 0, clear: clear) { _ in value() }; return }
    if onlySelection { for _ in 1...5 { clear(); try selection(name, value) }; return }
    for (s, l) in [("привет, как дела? ", Lang.en), ("hello, how are you? ", .ru), ("в Figma лежит макет ", .en)] { clear(); try type(s, on: l); expect(name, value(), s) }
    clear(); try type("привет ", on: .en); try option(); expect("\(name), ⌥ отменяет", value(), "ghbdtn "); try option(); expect("\(name), ⌥ возвращает", value(), "привет ")
    // Как человек: забыл сменить язык; сменил ⌘Space перед словом и печатает сразу; спохватился посреди слова.
    let mixed = "сегодня поставил github и потом figma опять сломалась ", plain = "открой settings и проверь layout перед тем как писать "
    clear(); try human(plain, on: .ru); expect("\(name), забыл сменить язык", value(), plain)
    for w in [0.0, 0.03, 0.06] { clear(); try human(plain, on: .ru, manual: true, wait: w); expect("\(name), ⌘Space перед словом, через \(Int(w * 1000)) мс", value(), plain) }
    // После 2 клавиш нажатие попало бы между «b» и «потом»: от «plan b» это не отличить, и слово намеренно не трогается.
    for k in [1, 3, 4, 5] { clear(); try human(mixed, on: .ru, slip: k, wait: 0.15); expect("\(name), ⌘Space после \(k) букв", value(), mixed) }
    clear(); try selection(name, value)
}
/// Выделенный текст: настоящий буфер обмена, его содержимое должно вернуться. Ждёт до 15 с: под нагрузкой браузер отвечает не сразу, а возврат и без неё занимает 2 с.
/// Пока буфер держит правку, читать его нельзя: «Glyph» примет это за ответ программы. Видны только номер записи и метка.
func selection(_ name: String, _ value: () -> String) throws {
    let board = NSPasteboard.general, had = board.string(forType: .string), mark = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    try type("привет мир", on: .ru); send(79); pump(0.3)
    let start = ProcessInfo.processInfo.systemUptime
    var log: [String] = [], text = value(), number = board.changeCount, secure = false, held = false, edited: Double?, back: Double?
    log.append("до правки \(text.debugDescription)")
    send(58, .maskAlternate, type: .flagsChanged); send(58, [], type: .flagsChanged)
    while edited == nil || back == nil {
        pump(0.005); try checkpoint()
        let t = ProcessInfo.processInfo.systemUptime - start, at = String(format: "%.2f с", t); if t > 15 { break }
        if IsSecureEventInputEnabled() != secure { secure.toggle(); log.append("\(at) защита ввода \(secure ? "включилась" : "выключилась")") }
        let now = value(); if now != text { text = now; log.append("\(at) текст \(now.debugDescription)"); if now == "ghbdtn vbh" { edited = t } }
        guard board.changeCount != number else { continue }
        number = board.changeCount; let ours = board.types?.contains(mark) == true
        log.append("\(at) буфер №\(number)\(ours ? ", правка" : "")"); if held, !ours { back = t }; held = ours
    }
    expect("\(name), выделенный текст", value(), "ghbdtn vbh")
    // Номер записи меняется раньше, чем в буфере появляется содержимое: сразу после смены он бывает пуст.
    let filled = Date().addingTimeInterval(1); while board.types?.isEmpty != false, Date() < filled { pump(0.005) }
    expect("\(name), буфер обмена", board.string(forType: .string) == had ? "прежний" : "изменён", "прежний")
    if let edited, let back { print(String(format: "  правка через %.2f с, буфер вернулся через %.2f с", edited, back)) } else { print("  " + log.joined(separator: "; ")) }
}
func textEdit() throws {
    if onlyHard { throw Stop(why: "для hard не годится: TextEdit сам меняет буквы и знаки") }
    let f = work.appendingPathComponent("Проверка Glyph.txt"); try! "".write(to: f, atomically: true, encoding: .utf8)
    let a = try launch(URL(fileURLWithPath: "/System/Applications/TextEdit.app"), args: ["-ApplePersistenceIgnoreState", "YES"], open: [f]); try front(a)
    // Окно документа появляется позже самой программы, под нагрузкой — на секунды.
    let end = Date().addingTimeInterval(10)
    while focused(a.processIdentifier) != "" { if Date() > end { throw Stop(why: "пустой документ не открылся: \(focused(a.processIdentifier).prefix(40))") }; pump(0.2) }
    var all = ""
    for (s, l) in [("привет, как дела? ", Lang.en), ("hello, how are you? ", .ru)] { all += s; try type(s, on: l); expect("TextEdit (заглавную в начале ставит macOS)", focused(a.processIdentifier).lowercased(), all) }
}
func terminal() throws {
    let out = work.appendingPathComponent("line.txt"), sh = work.appendingPathComponent("test.command")
    try! "#!/bin/zsh -f\necho 'Проверка Glyph, несколько секунд'\nexport LC_ALL=en_US.UTF-8\nfor i in \(onlyHard ? "1 2 3 4" : "1 2"); do v=''; vared -p '> ' v; print -r -- \"$v\" > '\(out.path)'\"$i\"; done\nsleep 5\n".write(to: sh, atomically: true, encoding: .utf8)
    try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sh.path)
    let a = try launch(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), args: ["-ApplePersistenceIgnoreState", "YES"], open: [sh]); try front(a); pump(1.5)
    func line(_ i: Int) -> String { send(36); pump(0.6); return ((try? String(contentsOfFile: out.path + "\(i)", encoding: .utf8)) ?? "<нет>").trimmingCharacters(in: .newlines) }
    // Строка попадает в файл по Enter. Русских слов в терминале Glyph не создаёт, поэтому неверных слов здесь заведомо больше.
    if onlyHard { var done: [Int: String] = [:]; try hard("Терминал", 0, clear: {}) { n in if done[n] == nil { done[n] = line(n + 1) }; return done[n]! }; return }
    try type("git status --short ", on: .ru); expect("Терминал, команда в русской раскладке", line(1), "git status --short ")
    try type("ghbdtn ", on: .en); expect("Терминал, латиница не тронута", line(2), "ghbdtn ")
}

// MARK: Ход проверки

guard safety.start() else { print("✗ macOS не дала поставить перехват"); exit(2) }
pump(0.3)
if !waitIdle() { finish(4, "– компьютером пользуются, проверка не начиналась") }
send(90); pump(0.3)
guard safety.blocked == 2, safety.passed == 0 else { finish(3, "✗ предохранитель не сработал, буквы не посылались") }
if installed {
    guard let t = NSRunningApplication.runningApplications(withBundleIdentifier: "local.tumbler").first else { finish(2, "✗ «Glyph» не запущен") }
    print("исправляет установленная программа: \(t.bundleURL?.path ?? "?")")
} else {
    guard NSRunningApplication.runningApplications(withBundleIdentifier: "local.tumbler").isEmpty else { finish(2, "✗ сначала закройте «Glyph» или добавьте installed") }
    let engine = Engine(detector: Detector(model: LanguageModel(url: root.appendingPathComponent("Resources/model.bin"))!, layouts: layouts), lang: startLang)
    let t = KeyboardTap(engine: engine); tap = t
    t.modeFor = { $0 != safety.allowed ? .off : NSRunningApplication(processIdentifier: $0)?.bundleIdentifier == "com.apple.Terminal" ? .toLatinOnly : .full }
    t.onSwitch = { l, n in DispatchQueue.main.async { switcher.select(l); t.perform { t.confirm(l, n) } } }
    switcher.onChange = { if let l = switcher.current { t.perform { t.layoutChanged(to: l, byUser: true) } } }
    let editor = SelectionEditor(tap: t) { layouts }
    editor.onSwapped = { l in switcher.select(l); t.perform { t.layoutChanged(to: l, byUser: false) } }
    t.onSelection = { g in DispatchQueue.main.async { editor.run(g) } }
    guard t.start() else { finish(2, "✗ macOS не дала поставить перехват") }
}
for what in args {
    for attempt in 1...3 {
        do {
            before = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
            guard waitIdle() else { throw Stop(why: "компьютером пользуются") }
            switch what {
            case "brave": try browser("Brave", "/Applications/Brave Browser.app")
            case "chrome": try browser("Chrome", "/Applications/Google Chrome.app")
            case "textedit": try textEdit()
            case "terminal": try terminal()
            default: throw Stop(why: "такой программы проверка не знает")
            }
            safety.allowed = -2; current?.forceTerminate(); current = nil; server?.terminate(); server = nil; pump(0.5)
            pending.removeAll { $0 == what }; break
        } catch {
            safety.allowed = -2; current?.forceTerminate(); current = nil; server?.terminate(); server = nil; pump(0.5)
            print("– \(what), попытка \(attempt): \((error as? Stop)?.why ?? "\(error)")")
            if attempt == 3 || Date() > deadline { print("✗ НЕ ПРОВЕРЕНО: \(what)"); break }
        }
    }
}
finish(failures == 0 && pending.isEmpty && !args.isEmpty ? 0 : 1, failures > 0 ? "✗ провалено: \(failures)" : pending.isEmpty ? "✓ готово" : "провалов в проверенном нет")
