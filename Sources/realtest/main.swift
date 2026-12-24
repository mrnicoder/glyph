// Проверка в настоящем режиме: общий перехват, настоящая раскладка системы, обычный путь клавиш.
// На несколько секунд открывает своё окно и печатает в него. Если вы в это время что-то нажмёте, проверка остановится.
//
// Предохранитель: последним в цепочке стоит второй перехват. Он гасит каждое тестовое нажатие, получатель которого — не это окно.
import AppKit
import Carbon
import Core
import Input

setvbuf(stdout, nil, _IOLBF, 0)
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let me = getpid(), testMark: Int64 = 0x5445_5354
let switcher = LayoutSwitcher()
guard let model = LanguageModel(url: root.appendingPathComponent("Resources/model.bin")), let layouts = switcher.pair, let startLang = switcher.current else { print("нет модели или раскладок"); exit(2) }
let keysOf: [Lang: [UInt16: Stroke]] = [.en: layouts[.en].strokes(lang: .en), .ru: layouts[.ru].strokes(lang: .ru)]

// MARK: Предохранитель

final class Guard {
    var port: CFMachPort!
    var blocked = 0, passed = 0, foreign = 0, armed = false
    func start() -> Bool {
        let mask: CGEventMask = 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue | 1 << CGEventType.flagsChanged.rawValue
        port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, e, info in
            let g = Unmanaged<Guard>.fromOpaque(info!).takeUnretainedValue()
            let mark = e.getIntegerValueField(.eventSourceUserData)
            guard mark == testMark || KeyboardTap.isOwn(mark) else { if type == .keyDown { g.foreign += 1 }; return Unmanaged.passUnretained(e) }
            if e.getIntegerValueField(.eventTargetUnixProcessID) == Int64(me) { g.passed += 1; return Unmanaged.passUnretained(e) }
            // Проверка ещё не печатает: это «Glyph» исправляет текст самого пользователя, мешать нельзя.
            if KeyboardTap.isOwn(mark), !g.armed { return Unmanaged.passUnretained(e) }
            g.blocked += 1
            return nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let port else { return false }
        let t = Thread { CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes); CFRunLoopRun() }
        t.qualityOfService = .userInteractive; t.start()
        return true
    }
    var alive: Bool { CGEvent.tapIsEnabled(tap: port) }
}
let safety = Guard()
/// Изображает чужую программу, которая съедает часть правок.
final class Thief {
    var port: CFMachPort!, skip = 0, eat = 0
    func start() -> Bool {
        port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: { _, type, e, info in
            let t = Unmanaged<Thief>.fromOpaque(info!).takeUnretainedValue()
            guard type == .keyDown, KeyboardTap.isOwn(e.getIntegerValueField(.eventSourceUserData)), t.eat > 0 else { return Unmanaged.passUnretained(e) }
            if t.skip > 0 { t.skip -= 1; return Unmanaged.passUnretained(e) }
            t.eat -= 1; return nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let port else { return false }
        let t = Thread { CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes); CFRunLoopRun() }
        t.qualityOfService = .userInteractive; t.start(); return true
    }
}
let thief = Thief()

// MARK: Окно

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
win.title = "Проверка Glyph, несколько секунд"
let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 120))
field.font = .systemFont(ofSize: 20)
for off in [\NSTextView.isAutomaticSpellingCorrectionEnabled, \.isAutomaticQuoteSubstitutionEnabled, \.isAutomaticDashSubstitutionEnabled, \.isAutomaticTextReplacementEnabled, \.isContinuousSpellCheckingEnabled, \.isAutomaticTextCompletionEnabled] { field[keyPath: off] = false }
if #available(macOS 15, *) { field.inlinePredictionType = .no }
win.contentView = field; win.center()

func pump(_ s: Double) {
    let end = Date().addingTimeInterval(s)
    while let e = app.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { app.sendEvent(e) }
}
let previous = NSWorkspace.shared.frontmostApplication
let engine = Engine(detector: Detector(model: model, layouts: layouts), lang: startLang)
let tap = KeyboardTap(engine: engine)
func finish(_ code: Int32, _ why: String) -> Never {
    tap.stop()
    switcher.select(startLang)
    win.orderOut(nil); previous?.activate(); pump(0.2)
    print("\(why)  [предохранитель: прошло в своё окно \(safety.passed), погашено \(safety.blocked)]")
    exit(code)
}

let source = CGEventSource(stateID: .privateState)
func send(_ code: Int, _ flags: CGEventFlags = [], type: CGEventType? = nil) {
    guard safety.alive else { finish(3, "✗ предохранитель выключился, проверка остановлена") }
    for down in type == nil ? [true, false] : [true] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)!
        if let type { e.type = type }
        e.flags = flags
        e.setIntegerValueField(.eventSourceUserData, value: testMark)
        e.post(tap: .cgSessionEventTap)
    }
}
func checkpoint() {
    if safety.foreign > 0 { finish(4, "– вы что-то нажали, проверка остановлена") }
    if !app.isActive || !win.isKeyWindow { finish(4, "– окно потеряло фокус, проверка остановлена") }
}

// MARK: Подготовка

guard safety.start() else { print("✗ macOS не дала поставить перехват"); exit(2) }
let deadline = Date().addingTimeInterval(80)
while CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 12 || IsSecureEventInputEnabled() {
    if Date() > deadline { print("– компьютером пользуются, проверка не начиналась"); exit(4) }
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
}
safety.foreign = 0
// Сначала сам предохранитель: безобидная F20, пока активна чужая программа, должна быть погашена.
send(90); pump(0.2)
guard safety.blocked == 2, safety.passed == 0 else { finish(3, "✗ предохранитель не сработал, буквы не посылались") }
print("✓ предохранитель гасит нажатия для чужих окон")

tap.modeFor = { $0 == me ? .full : .off }
tap.onSwitch = { l, n in DispatchQueue.main.async { switcher.select(l); tap.perform { tap.confirm(l, n) } } }
switcher.onChange = { if let l = switcher.current { tap.perform { tap.layoutChanged(to: l, byUser: true) } } }
guard thief.start(), tap.start() else { finish(2, "✗ macOS не дала поставить перехват") }
win.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true); win.makeFirstResponder(field)
safety.armed = true
let t0 = Date(); while !(app.isActive && win.isKeyWindow), Date().timeIntervalSince(t0) < 1.5 { pump(0.05) }
checkpoint()

// MARK: Сценарии

var failures = 0
func expect(_ what: String, _ got: String, _ want: String) {
    if got != want { failures += 1 }
    print("\(got == want ? "✓" : "✗") \(what): \(got == want ? got.debugDescription : "получено \(got.debugDescription), ожидалось \(want.debugDescription)")")
}
func type(_ s: String, on start: Lang, delay: Double) {
    field.string = ""
    switcher.select(start); tap.perform { tap.layoutChanged(to: start, byUser: false); engine.reset() }
    pump(0.12)
    var intent = Lang.ru
    let u = Array(s.utf16)
    for i in 0..<u.count {
        checkpoint()
        if i == 0 || u[i - 1] == 32 {
            for c in u[i...].prefix(while: { $0 != 32 }) { if LanguageModel.letter(c, .en) != 0 { intent = .en; break }; if LanguageModel.letter(c, .ru) != 0 { intent = .ru; break } }
        }
        if u[i] == 32 { send(49) } else { let k = keysOf[intent]![u[i]]!; send(Int(k.code), k.shift ? .maskShift : []) }
        pump(delay)
    }
    pump(0.3); checkpoint()
}
for (s, l, end) in [("привет, как дела? ", Lang.en, Lang.ru), ("hello, how are you? ", .ru, .en), ("в Figma лежит макет ", .en, .ru)] {
    for delay in [0.03, 0.008] {
        type(s, on: l, delay: delay)
        expect("пауза \(Int(delay * 1000)) мс", field.string, s)
        expect("  раскладка системы", switcher.current == end && SystemLayouts.currentID() == (end == .en ? switcher.en : switcher.ru)?.id ? "верная" : "неверная", "верная")
    }
}
type("привет ", on: .en, delay: 0.02)
func option() { send(58, .maskAlternate, type: .flagsChanged); send(58, [], type: .flagsChanged); pump(0.35); checkpoint() }
option(); expect("⌥ отменяет исправление", field.string, "ghbdtn ")
option(); expect("⌥ ещё раз возвращает", field.string, "привет ")
// Клавиши сразу после ⌥ не должны вклиниться в правку. Пауза — через usleep: разбор очереди окна её бы растянул.
for ms in [0, 1, 2, 5, 20] {
    for _ in 0..<3 {
        tap.perform { engine.never = [] }
        type("привет", on: .ru, delay: 0.008)
        send(58, .maskAlternate, type: .flagsChanged); send(58, [], type: .flagsChanged)
        for digit in [18, 19, 20] { usleep(UInt32(ms * 1000)); send(digit) }
        pump(0.3); checkpoint()
        expect("⌥ и сразу цифры, пауза \(ms) мс", field.string, "ghbdtn123")
    }
}
expect("⌥ не залип", CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate) ? "залип" : "отпущен", "отпущен")
// Часть правки пропала — слово всё равно должно получиться целиком.
var troubles = 0; tap.onTrouble = { if $0 { troubles += 1 } }
for (skip, eat) in [(0, 6), (0, 3), (3, 3), (1, 1), (4, 1), (0, 20)] {
    for delay in [0.03, 0.008] {
        tap.perform { engine.never = [] }
        thief.skip = skip; thief.eat = eat
        type("привет, как дела? ", on: .en, delay: delay); let left = thief.eat; thief.eat = 0
        expect("съедено \(eat - left) после \(skip), пауза \(Int(delay * 1000)) мс", field.string, "привет, как дела? ")
    }
}
thief.skip = 0; thief.eat = 100_000; type("привет, как дела? ", on: .en, delay: 0.02); thief.eat = 0
expect("съедено всё: программа об этом сообщила", troubles > 0 ? "да" : "нет", "да")
finish(failures == 0 ? 0 : 1, failures == 0 ? "✓ готово" : "✗ провалено: \(failures)")
