// Живая проверка на настоящих системных событиях.
//
// Перехват ставится только на этот процесс, и клавиши посылаются только ему: ни ваш текст, ни раскладка, ни другие программы не затронуты.
//   livetest              — сценарии в текстовом поле и в веб-странице
//   livetest selection    — только выделенный текст и буфер обмена
//   livetest latency      — сколько времени перехват добавляет к нажатию
//   livetest units        — жесты, состояния и автозамены: без окна и без разрешений
import AppKit
import Core
import Input
import WebKit

setvbuf(stdout, nil, _IOLBF, 0)
if CommandLine.arguments.contains("units") { units(); finish() }
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
guard let model = LanguageModel(url: root.appendingPathComponent("Resources/model.bin")),
      let en = SystemLayouts.installed(id: "com.apple.keylayout.ABC", lang: .en),
      let ru = SystemLayouts.installed(id: "com.apple.keylayout.RussianWin", lang: .ru) else { fatalError("нет модели или раскладок") }
let layouts = LayoutPair(en: en, ru: ru)
let keysOf: [Lang: [UInt16: Stroke]] = [.en: en.strokes(lang: .en), .ru: ru.strokes(lang: .ru)]

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)        // окно никогда не заберёт фокус у пользователя
final class TestWindow: NSWindow { override var canBecomeKey: Bool { true } }
let win = TestWindow(contentRect: NSRect(x: 20, y: 20, width: 460, height: 160), styleMask: [.borderless], backing: .buffered, defer: false)
/// Поле с собственным буфером обмена: буфер пользователя в проверке не участвует.
let board = NSPasteboard(name: .init("local.tumbler.livetest"))
var copyDelay = 0.0, pasteDelay = 0.0, copiesFile = false, pastes = 0
var afterCopy: (() -> Void)?       // выполнить сразу, как программа скопировала
final class TestTextView: NSTextView {
    override func performKeyEquivalent(with e: NSEvent) -> Bool { false }
    override func keyDown(with e: NSEvent) {
        guard e.modifierFlags.contains(.command) else { super.keyDown(with: e); return }
        let r = selectedRange(), selected = (string as NSString).substring(with: r)
        // Программа под нагрузкой доходит до ⌘C и ⌘V с опозданием.
        if e.keyCode == 8 { after(copyDelay) { [self] in
            if copiesFile {
                let i = NSPasteboardItem(); i.setString("file:///tmp/ghbdtn.txt", forType: .fileURL); i.setString("ghbdtn.txt", forType: .string)
                board.clearContents(); board.writeObjects([i])
            } else if r.length > 0 { board.clearContents(); board.setString(selected, forType: .string) }
            afterCopy?()
        } }
        if e.keyCode == 9 { after(pasteDelay) { [self] in pastes += 1; if let s = board.string(forType: .string) { insertText(s, replacementRange: r) } } }
    }
    private func after(_ s: Double, _ block: @escaping () -> Void) { if s == 0 { block() } else { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: block) } }
}
let textView = TestTextView(frame: NSRect(x: 0, y: 80, width: 460, height: 80))
for off in [\NSTextView.isAutomaticSpellingCorrectionEnabled, \.isAutomaticQuoteSubstitutionEnabled, \.isAutomaticDashSubstitutionEnabled, \.isAutomaticTextReplacementEnabled, \.isContinuousSpellCheckingEnabled] { textView[keyPath: off] = false }
let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 460, height: 80))
win.contentView!.addSubview(textView); win.contentView!.addSubview(web)
win.alphaValue = 0.02
win.orderBack(nil)

// «Система»: раскладка меняется не мгновенно, а с задержкой, как в жизни.
var systemLang = Lang.en
var lag = 0.03
let engine = Engine(detector: Detector(model: model, layouts: layouts), lang: .en)
let tap = KeyboardTap(engine: engine)
tap.onSwitch = { l, n in DispatchQueue.main.asyncAfter(deadline: .now() + lag) { systemLang = l; tap.perform { tap.confirm(l, n) } } }

let source = CGEventSource(stateID: .privateState)
func post(_ code: Int, shift: Bool = false, char: UInt16? = nil, with extra: CGEventFlags = []) {
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)!
        e.flags = shift ? extra.union(.maskShift) : extra
        if var c = char ?? { let c = layouts[systemLang].char(UInt8(code), shift: shift, caps: false); return c == 0 ? nil : c }() { e.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c) }
        e.postToPid(getpid())
    }
}
func modifier(_ code: Int, _ flags: CGEventFlags) {
    for f in [flags, []] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: !f.isEmpty)!
        e.type = .flagsChanged; e.flags = f; e.postToPid(getpid())
    }
}
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
/// Щелчок далеко за окном: адресован только этой программе, указатель на экране не двигается.
func click() {
    for t in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: CGPoint(x: -9000, y: -9000), mouseButton: .left)!.postToPid(getpid())
    }
    pump(0.1)
}

// Клавиши приходят в окно напрямую: программа не активна, поэтому обычный путь не сработает.
var received: [UInt64] = [], lastCode: UInt16 = 999, enters: [Bool] = []       // enters — был ли с Enter зажат Shift
NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in
    if e.type == .keyDown { received.append(mach_absolute_time()); lastCode = e.keyCode; if e.keyCode == 36 { enters.append(e.modifierFlags.contains(.shift)) } }
    if e.type == .keyDown, e.modifierFlags.contains(.command) { textView.keyDown(with: e) } else { win.sendEvent(e) }
    return nil
}
/// Разбирает очередь событий вручную: у программы без права на активацию цикл событий не запущен.
func pump(_ s: Double) {
    let end = Date().addingTimeInterval(s)
    while let e = app.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { app.sendEvent(e) }
}

/// Набирает текст так, как набрал бы человек, забывший переключить раскладку.
func type(_ s: String, on start: Lang, delay: Double) { begin(on: start); keys(s, delay: delay) }
func begin(on start: Lang) {
    tap.perform { engine.reset(); tap.layoutChanged(to: start, byUser: false); engine.reset() }
    systemLang = start
    pump(0.05)
}
func keys(_ s: String, delay: Double) {
    var intent = Lang.ru
    func script(_ c: UInt16) -> Lang? { LanguageModel.letter(c, .en) != 0 ? .en : LanguageModel.letter(c, .ru) != 0 ? .ru : nil }
    let u = Array(s.utf16)
    for i in 0..<u.count {
        if i == 0 || u[i - 1] == 32, let l = u[i...].prefix(while: { $0 != 32 }).lazy.compactMap(script).first { intent = l }
        lastCode = 999
        let code = u[i] == 32 ? 49 : Int(keysOf[intent]![u[i]]!.code)
        if code == 49 { post(49, char: 32) } else { post(code, shift: keysOf[intent]![u[i]]!.shift) }
        // Следующая клавиша — только когда дошла эта: в тестовом окне порядок держит стенд, а не система.
        let end = Date().addingTimeInterval(0.2)
        while lastCode != UInt16(code), Date() < end { pump(0.0005) }
        pump(delay)
    }
    pump(0.25)
}

func inTextView() {
    win.makeFirstResponder(textView)
    for (s, l) in [("привет, как дела? ", Lang.en), ("hello, how are you? ", .ru), ("я думаю, что всё хорошо ", .en), ("скачал Telegram и поставил ", .en), ("в Figma лежит макет ", .en), ("git commit -m ", .ru), ("Объясни ещё раз ", .en)] {
        for delay in [0.03, 0.0] {
            textView.string = ""
            type(s, on: l, delay: delay)
            expect("текстовое поле, пауза \(Int(delay * 1000)) мс", textView.string, s)
        }
    }
    textView.string = ""
    type("привет ", on: .en, delay: 0.005); modifier(58, .maskAlternate); pump(0.2)
    expect("⌥ отменяет исправление", textView.string, "ghbdtn ")
    modifier(58, .maskAlternate); pump(0.2)
    expect("⌥ ещё раз возвращает", textView.string, "привет ")
    tap.perform { engine.never = []; engine.snippets = ["мск": "Москва"] }
    textView.string = ""
    type("еду в мск ", on: .ru, delay: 0.005)
    expect("автозамена", textView.string, "еду в Москва ")
    tap.perform { engine.snippets = ["адр": "Москва\nТверская, 1"] }
    textView.string = ""; enters = []
    type("адр ", on: .ru, delay: 0.005)
    expect("автозамена в две строки", textView.string, "Москва\nТверская, 1 ")
    expect("перевод строки пришёл с ⇧: мессенджер не отправит первую строку", "\(enters)", "[true]")
    tap.perform { engine.snippets = [:]; tap.modeFor = { _ in .off }; tap.forgetTarget() }
    textView.string = ""
    type("привет ", on: .en, delay: 0.005)
    expect("правило «не вмешиваться»", textView.string, "ghbdtn ")
    tap.perform { tap.modeFor = { _ in .full }; tap.forgetTarget() }
}

/// После щелчка и стрелок курсор может стоять посреди слова: «ый» — не слово «sq». После Enter и смены программы слово начинается заново.
func inMiddle() {
    win.makeFirstResponder(textView)
    func tail(_ what: String, _ move: () -> Void) {
        textView.string = ""; begin(on: .ru); move(); keys("ый ", delay: 0.005)
        expect("\(what): конец слова не тронут", textView.string.trimmingCharacters(in: .newlines), "ый ")
    }
    func fresh(_ what: String, _ move: () -> Void) {
        textView.string = ""; begin(on: .en); move(); keys("не ", delay: 0.005)
        expect("\(what): первое слово исправлено", textView.string.trimmingCharacters(in: .whitespacesAndNewlines), "не")
    }
    func press(_ code: Int, _ f: CGEventFlags = []) { post(code, char: 0xF700, with: f); pump(0.05) }
    tap.perform { tap.prepare(getpid(), .full) }
    tail("щелчок") { click() }
    for (name, code) in [("←", 123), ("→", 124), ("↓", 125), ("↑", 126), ("Home", 115), ("End", 119), ("PgUp", 116), ("PgDn", 121), ("⌦", 117)] { tail(name) { press(code) } }
    tail("⌥←") { press(123, .maskAlternate) }
    tail("⌘→") { press(124, .maskCommand) }
    tail("⇧←") { press(123, .maskShift) }
    fresh("Enter") { press(36) }
    fresh("Tab") { press(48) }
    fresh("⌘L") { press(37, .maskCommand) }
    fresh("⌘Пробел") { press(49, .maskCommand) }
    // Другую программу изображает forgetTarget: следующее нажатие для перехвата — первое в новой программе.
    fresh("щелчок привёл в другую программу") { tap.perform { tap.prepare(1, .full) }; click(); tap.perform { tap.forgetTarget(); tap.prepare(getpid(), .full) } }
    tail("перешли в программу и щёлкнули в ней") { tap.perform { tap.forgetTarget(); tap.prepare(getpid(), .full) }; click() }
}

func chord(_ steps: [(Int, CGEventFlags)], pause: Double = 0) {
    for (code, f) in steps {
        let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: true)!
        e.type = .flagsChanged; e.flags = f; e.postToPid(getpid())
        if pause > 0 { pump(pause) }
    }
    pump(0.75)
}
/// Ждёт нужного результата до 5 с: на занятой машине правка приходит позже, но прийти обязана.
func expectSoon(_ what: String, _ got: () -> String, _ want: String) {
    let end = Date().addingTimeInterval(5)
    while got() != want, Date() < end { pump(0.05) }
    expect(what, got(), want)
}
/// Прежнее содержимое буфера, которое отдают по просьбе; `during` выполняется, пока его ждут.
final class SlowProvider: NSObject, NSPasteboardItemDataProvider {
    private let during: () -> Void
    private(set) var asked = 0
    init(_ during: @escaping () -> Void) { self.during = during }
    func pasteboard(_ b: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        asked += 1
        item.setString("прежнее содержимое", forType: type)
        during()
    }
}
func inSelection() {
    win.makeFirstResponder(textView)
    var beforePaste: (() -> Void)?      // выполнить, когда ответ на ⌘C уже принят, а ⌘V ещё не послан
    var swapped = 0
    let editor = SelectionEditor(tap: tap, board: board) { beforePaste?(); return layouts }
    editor.onSwapped = { _ in swapped += 1 }
    tap.onSelection = { g in DispatchQueue.main.async { editor.run(g) } }
    let option: [(Int, CGEventFlags)] = [(58, .maskAlternate), (58, [])]
    func select(_ s: String) {
        tap.perform { engine.reset() }
        textView.string = s; textView.selectAll(nil)
        board.clearContents(); board.setString("прежнее содержимое", forType: .string); pump(0.05)
    }
    select("ghbdtn? rfr ltkf&"); chord(option)
    expectSoon("⌥ на выделенном", { textView.string }, "привет, как дела?")
    expectSoon("буфер обмена возвращён", { board.string(forType: .string) ?? "" }, "прежнее содержимое")
    chord(option)
    expectSoon("⌥ ещё раз", { textView.string }, "ghbdtn? rfr ltkf&")
    select("привет, мир"); chord([(58, .maskAlternate), (56, [.maskAlternate, .maskShift]), (56, .maskAlternate), (58, [])])
    expectSoon("⌥⇧ меняет регистр", { textView.string }, "ПРИВЕТ, МИР")
    select("Щука и Юля"); chord([(58, .maskAlternate), (59, [.maskAlternate, .maskControl]), (59, .maskAlternate), (58, [])])
    expectSoon("⌥⌃ пишет транслитом", { textView.string }, "Shchuka i Yulya")
    select("не трогать"); chord(option, pause: 0.6)
    expect("долгое удержание ⌥ — не жест", textView.string, "не трогать")
    textView.string = "ничего не выделено"; textView.setSelectedRange(NSRange(location: 3, length: 0)); chord(option)
    expect("без выделения ничего не меняется", textView.string, "ничего не выделено")
    expect("и буфер цел", board.string(forType: .string) ?? "", "прежнее содержимое")
    click()                                                 // программа перестаёт ждать ответа на ⌘C

    // Программа занята: ⌘C и ⌘V она обработает с опозданием.
    for c in [0, 0.3, 0.7, 1.5] {
        for p in [0, 0.3, 0.7, 1.5] {
            copyDelay = c; pasteDelay = p
            select("ghbdtn? rfr ltkf&"); chord(option); pump(c + p + 0.4)
            expectSoon("⌘C через \(c) с, ⌘V через \(p) с", { "\(textView.string) | \(board.string(forType: .string) ?? "пусто")" }, "привет, как дела? | прежнее содержимое")
        }
    }
    copyDelay = 0; pasteDelay = 0.2
    select("ghbdtn"); modifier(58, .maskAlternate); pump(0.15); _ = board.string(forType: .string); pump(1)
    expectSoon("менеджер буфера прочёл раньше программы", { textView.string }, "привет")
    pasteDelay = 1
    select("ghbdtn"); modifier(58, .maskAlternate); pump(0.4)
    board.clearContents(); board.setString("скопировал сам", forType: .string); pump(1.5)
    expect("скопированное человеком не затёрто", board.string(forType: .string) ?? "", "скопировал сам")

    // Человек не стал ждать ответа на ⌘C: правки нет, а следующий жест работает сразу.
    copyDelay = 0; pasteDelay = 0; pastes = 0
    for (what, act) in [("клавиша", { post(124, char: 0xF703) }), ("щелчок", { click() })] as [(String, () -> Void)] {
        copyDelay = 600; select("ghbdtn"); modifier(58, .maskAlternate); pump(0.6); act(); pump(0.1)
        expect("\(what) прекращает ожидание, буфер цел", "\(pastes) \(board.string(forType: .string) ?? "")", "0 прежнее содержимое")
        copyDelay = 0; select("ghbdtn"); chord(option)
        expectSoon("и следующий жест срабатывает", { textView.string }, "привет"); pastes = 0
    }

    // Щелчком человек мог выбрать «Копировать» в меню. Выделение пустое, на ⌘C программа не отвечает: буфер изменил он сам.
    select(""); modifier(58, .maskAlternate); pump(0.2); click()
    board.clearContents(); board.setString("скопировал мышью", forType: .string); pump(2)
    expect("скопированное мышью в окне ожидания не затёрто", board.string(forType: .string) ?? "пусто", "скопировал мышью")
    for (what, act) in [("⌘⇧C", { post(8, with: [.maskCommand, .maskShift]) }), ("Enter", { post(36, char: 13) })] as [(String, () -> Void)] {
        select(""); modifier(58, .maskAlternate); pump(0.2); act(); pump(0.1)
        board.clearContents(); board.setString("скопировал сам", forType: .string); pump(2)
        expect("\(what) в окне ожидания, скопированное не затёрто", board.string(forType: .string) ?? "пусто", "скопировал сам")
    }

    // Ответ на ⌘C опоздал, а человек уже продолжил работу: вставки нет. После клавиши буфер возвращён, после щелчка его не трогаем.
    func soon(_ what: String, _ want: String) { expectSoon(what, { "\(pastes) \(textView.string) | \(board.string(forType: .string) ?? "пусто")" }, want) }
    copyDelay = 1
    for (what, act, left) in [("клавиша", { post(124, char: 0xF703) }, "прежнее содержимое"), ("щелчок", { click() }, "ghbdtn")] as [(String, () -> Void, String)] {
        pastes = 0; select("ghbdtn"); modifier(58, .maskAlternate); pump(0.3); act(); pump(2)
        soon("\(what), а ⌘C ответил через 1 с", "0 ghbdtn | \(left)")
    }
    copyDelay = 0; pastes = 0; select("ghbdtn")
    afterCopy = { afterCopy = nil; post(124, char: 0xF703); Thread.sleep(forTimeInterval: 0.05) }
    modifier(58, .maskAlternate); pump(2)
    soon("клавиша сразу после ответа на ⌘C", "0 ghbdtn | прежнее содержимое")
    // Главный поток занят, и об отмене он узнаёт поздно: решать должен поток перехвата.
    let key = { post(124, char: 0xF703); Thread.sleep(forTimeInterval: 0.05) }
    for n in 1...10 {
        pastes = 0; swapped = 0; select("ghbdtn")
        afterCopy = { afterCopy = nil; key() }
        modifier(58, .maskAlternate); pump(0.5)
        soon("клавиша после ответа на ⌘C, раз \(n)", "0 ghbdtn | прежнее содержимое")
        expect("и раскладка прежняя", "\(swapped)", "0")
        select("ghbdtn")
        beforePaste = { beforePaste = nil; key() }
        modifier(58, .maskAlternate); pump(0.5)
        soon("клавиша перед самым ⌘V, раз \(n)", "0 ghbdtn | прежнее содержимое")
        expect("и раскладка прежняя", "\(swapped)", "0")
    }
    // Человек сам вырезал или скопировал, пока главный поток занят: весть о его нажатии приходит позже, чем видна запись в буфере.
    let cut = { (text: String) in
        post(7, with: .maskCommand); Thread.sleep(forTimeInterval: 0.05)
        board.clearContents(); board.setString(text, forType: .string)
    }
    for n in 1...5 {
        for (what, text) in [("⌘X после ответа на ⌘C", "вырезал сам"), ("то же, но преобразовать нечего", "123")] {
            pastes = 0; swapped = 0; select("ghbdtn")
            afterCopy = { afterCopy = nil; Thread.sleep(forTimeInterval: 0.03); cut(text) }
            modifier(58, .maskAlternate); pump(2)
            expect("\(what), раз \(n)", "\(pastes) \(swapped) \(textView.string) | \(board.string(forType: .string) ?? "пусто")", "0 0 ghbdtn | \(text)")
        }
        // Прежний буфер отдают медленно, и ⌘X приходится на его чтение. Вырезанного в окне уже нет, на ⌘C оно не ответит.
        pastes = 0; swapped = 0; select("ghbdtn")
        let slow = SlowProvider { textView.string = ""; cut("вырезал сам") }, item = NSPasteboardItem()
        item.setDataProvider(slow, forTypes: [.string]); board.clearContents(); board.writeObjects([item])
        modifier(58, .maskAlternate); pump(2)
        expect("⌘X, пока читается прежний буфер, раз \(n)", "\(slow.asked) \(pastes) \(swapped) \(textView.string) | \(board.string(forType: .string) ?? "пусто")", "1 0 0  | вырезал сам")
    }
    // Перехват выключен, служебное нажатие пропало: вставки нет, а буфер через 10 с возвращён.
    pastes = 0; swapped = 0; select("ghbdtn")
    beforePaste = { beforePaste = nil; tap.stop() }
    modifier(58, .maskAlternate); pump(8)
    expect("служебное нажатие пропало, 8 с: вставка ещё ждёт", board.string(forType: .string) ?? "пусто", "привет")
    pump(3); beforePaste = nil           // помешала защита ввода — ловушка не должна сработать в чужой проверке
    soon("через 10 с буфер возвращён", "0 ghbdtn | прежнее содержимое")
    expect("и раскладка прежняя, перехват снова включён", "\(swapped) \(tap.start(.process(getpid())))", "0 true")
    // Второй жест, пока первый ещё ждёт свой ответ: выполняется после, и чужой ответ ему не достаётся.
    // Был щелчок, поэтому опоздавший ответ первого («ghbdtn») считается буфером человека: его второй жест и возвращает.
    copyDelay = 1; pastes = 0; select("ghbdtn"); modifier(58, .maskAlternate); pump(0.2); click()
    textView.string = "руддщ"; textView.selectAll(nil); modifier(58, .maskAlternate); pump(3)
    soon("второй жест в окне ожидания", "1 hello | ghbdtn")
    pastes = 0; select("ghbdtn"); modifier(58, .maskAlternate); pump(0.2); click()
    textView.string = "скопирую сам"; textView.selectAll(nil); post(8, with: .maskCommand); pump(3)
    soon("⌘C человека в окне ожидания", "0 скопирую сам | скопирую сам")
    copyDelay = 0

    pasteDelay = 1.5; pastes = 0; select("ghbdtn"); modifier(58, .maskAlternate); pump(0.15); _ = board.string(forType: .string); pump(3)
    soon("менеджер буфера прочёл первым, ⌘V через 1,5 с", "1 привет | прежнее содержимое")
    pasteDelay = 0; pastes = 0; select("ghbdtn"); modifier(58, .maskAlternate); pump(0.3); modifier(58, .maskAlternate); pump(0.3)
    expect("повторное ⌥ через 0,3 с сработало сразу", "\(pastes) \(textView.string)", "2 ghbdtn")
    soon("и буфер исходный", "2 ghbdtn | прежнее содержимое")
    // Выделенное читает свой разбор: общий принадлежит потоку клавиатуры.
    select("ghbвет"); modifier(58, .maskAlternate); pump(0.4)
    let touched = Mirror(reflecting: engine.detector).children.compactMap { $0.value as? [UInt8] }.contains { $0.contains { $0 != 0 } }
    expect("слово собрано, разбор потока клавиатуры не задет", "\(textView.string) \(touched)", "привет false")
    soon("буфер возвращён", "\(pastes) привет | прежнее содержимое")

    copiesFile = true; pastes = 0
    select(""); chord(option); pump(0.5)
    expect("выделен файл: вставок", "\(pastes)", "0")
    expectSoon("и буфер возвращён", { board.string(forType: .string) ?? "" }, "прежнее содержимое")
    copiesFile = false
    select("ghbdtn")
    let big = NSPasteboardItem()
    big.setData(Data(count: 40_000_000), forType: .png); big.setData(Data(count: 40_000_000), forType: .tiff); big.setString("подпись", forType: .string)
    board.clearContents(); board.writeObjects([big]); chord(option); pump(2)
    let kept = board.pasteboardItems?.first
    expect("большой буфер возвращён целиком", "\(textView.string) \(kept?.data(forType: .png)?.count ?? 0) \(kept?.data(forType: .tiff)?.count ?? 0) \(kept?.string(forType: .string) ?? "")", "привет 40000000 40000000 подпись")
    board.releaseGlobally()
}

/// macOS не включила раскладку: движок должен знать настоящую, иначе следующее слово останется «vbh».
func refusedSwitch() {
    win.makeFirstResponder(textView)
    let normal = tap.onSwitch
    var asked = 0
    tap.onSwitch = { _, n in DispatchQueue.main.async { asked = n } }
    textView.string = ""; type("привет ", on: .en, delay: 0.005)
    tap.perform { tap.refuse(asked, actual: .en) }; pump(0.6)       // дольше, чем перехват дописывает буквы сам
    keys("мир ", delay: 0.005); pump(0.4)
    expect("раскладка не переключилась, правки продолжаются", textView.string, "привет мир ")
    tap.onSwitch = normal
}
/// Перехват не ответил вовремя: macOS его отключает, а мы считаем такие случаи.
func timeout() {
    win.makeFirstResponder(textView)
    var count = 0
    tap.onTimeout = { DispatchQueue.main.async { count += 1 } }
    begin(on: .en); tap.perform { Thread.sleep(forTimeInterval: 3) }; post(0); pump(4)
    post(0); pump(1)            // уведомление об отключении иногда приходит только со следующей клавишей
    expect("отключение по таймауту посчитано", "\(count)", "1")
    // Так делает само приложение: раз в секунду смотрит, работает ли перехват, и ставит его заново.
    count = 0; tap.perform { Thread.sleep(forTimeInterval: 3) }; post(0); pump(2)
    expect("перехват отключён", "\(tap.isRunning)", "false")
    _ = tap.start(.process(getpid())); pump(1)
    expect("перехват поставлен заново, случай посчитан", "\(tap.isRunning) \(count)", "true 1")
    textView.string = ""; type("привет ", on: .en, delay: 0.005)
    expect("и перехват снова работает", textView.string, "привет ")
}

func js(_ s: String) -> String { var r: String?; web.evaluateJavaScript(s) { v, _ in r = v as? String ?? "" }; while r == nil { pump(0.01) }; return r! }
func inWeb() {
    web.loadHTMLString("<textarea id=a rows=1></textarea><div id=b contenteditable></div>", baseURL: nil)
    pump(1.0)
    win.makeFirstResponder(web)
    for (id, get) in [("a", "a.value"), ("b", "b.innerText")] {
        for (s, l) in [("привет, как дела?", Lang.en), ("hello, how are you?", .ru)] {
            _ = js("document.getElementById('\(id)').focus(); a.value=''; b.innerText=''; ''")
            type(s, on: l, delay: 0.001)
            expect("веб-страница, \(id == "a" ? "textarea" : "contenteditable")", js(get).replacingOccurrences(of: "\u{a0}", with: " "), s)
        }
    }
}

func latency() {
    win.makeFirstResponder(textView)
    var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
    func run() -> [Double] {
        var out: [Double] = []
        let text = Array("это обычный текст который набирают в верной раскладке ".utf16)
        for i in 0..<800 {
            let c = text[i % text.count], k = c == 32 ? 49 : Int(keysOf[.ru]![c]!.code)
            received = []
            let t = mach_absolute_time()
            post(k, char: c)
            while received.isEmpty { pump(0.0005) }
            out.append(Double(received[0] - t) * Double(tb.numer) / Double(tb.denom) / 1000)
            if i % 100 == 0 { textView.string = "" }
        }
        return out.sorted()
    }
    func show(_ name: String, _ v: [Double]) { print(String(format: "%@: медиана %.0f мкс, 95 %% быстрее %.0f мкс", name, v[v.count / 2], v[v.count * 95 / 100])) }
    systemLang = .ru
    tap.stop(); _ = run()
    let without = run(); show("без перехвата", without)
    _ = tap.start(.process(getpid())); tap.perform { tap.layoutChanged(to: .ru, byUser: false) }
    let with = run(); show("с перехватом ", with)
    tap.stop()
    let again = run(); show("снова без него", again)
    print(String(format: "перехват добавляет к нажатию около %.0f мкс", with[with.count / 2] - (without[without.count / 2] + again[again.count / 2]) / 2))
}

guard tap.start(.process(getpid())) else { print("✗ macOS не дала поставить перехват"); exit(2) }
if CommandLine.arguments.contains("latency") { latency() } else if CommandLine.arguments.contains("selection") { inSelection() } else { inTextView(); inMiddle(); refusedSwitch(); inSelection(); inWeb(); timeout() }
finish()
