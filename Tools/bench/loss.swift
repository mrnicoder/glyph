// Считает нажатия в начале и в конце цепочки. Все тестовые и ответные нажатия гасятся в конце: ни одно не доходит до программ.
import AppKit
import Carbon
setvbuf(stdout, nil, _IOLBF, 0)
let T: Int64 = 0x5445_5354, O: Int64 = 0x544D_424C
var head: [Int64: Double] = [:], tail: [Int64: Double] = [:], foreign = 0, own = 0, disabled = 0
func now() -> Double { ProcessInfo.processInfo.systemUptime }
let mask: CGEventMask = 1 << 10 | 1 << 11
let tailPort = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, t, e, _ in
  if t.rawValue > 100 { disabled += 1; CGEvent.tapEnable(tap: tailPort, enable: true); return Unmanaged.passUnretained(e) }
  let v = e.getIntegerValueField(.eventSourceUserData), m = v & 0xFFFF_FFFF
  if m == T { if t == .keyDown { tail[v >> 32] = now() }; return nil }
  if m == O { if t == .keyDown { own += 1 }; return nil }
  if t == .keyDown { foreign += 1 }; return Unmanaged.passUnretained(e) }, userInfo: nil)!
let headPort = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, t, e, _ in
  let v = e.getIntegerValueField(.eventSourceUserData); if t == .keyDown, v & 0xFFFF_FFFF == T { head[v >> 32] = now() }; return Unmanaged.passUnretained(e) }, userInfo: nil)!
let th = Thread { for p in [tailPort, headPort] { CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, p, 0), .commonModes) }; CFRunLoopRun() }
th.qualityOfService = .userInteractive; th.start(); usleep(300_000)
let list = TISCreateInputSourceList(nil, false).takeRetainedValue() as! [TISInputSource]
let was = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
func id(_ s: TISInputSource) -> String { Unmanaged<CFString>.fromOpaque(TISGetInputSourceProperty(s, kTISPropertyInputSourceID)!).takeUnretainedValue() as String }
let abc = list.first { id($0) == "com.apple.keylayout.ABC" }!
let keep = CommandLine.arguments.contains("keep")
while CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 5 { usleep(300_000) }
let src = CGEventSource(stateID: .privateState); if CommandLine.arguments.contains("zero") { src?.localEventsSuppressionInterval = 0 }
var n: Int64 = 0, sent: [Int64: Double] = [:]
for _ in 0..<5 {
  if foreign > 0 { print("вы что-то нажали, стоп"); break }
  TISSelectInputSource(keep ? was : abc); RunLoop.main.run(until: Date().addingTimeInterval(0.35))
  for k in [5, 4, 11, 2, 17, 45, 49, 15, 3, 15, 49, 37, 17, 40, 3, 49] as [CGKeyCode] {
    n += 1; for d in [true, false] { let e = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: d)!; e.flags = []; e.setIntegerValueField(.eventSourceUserData, value: n << 32 | T); if d { sent[n] = now() }; e.post(tap: .cgSessionEventTap) }
    RunLoop.main.run(until: Date().addingTimeInterval(0.025)) } }
RunLoop.main.run(until: Date().addingTimeInterval(1.5)); TISSelectInputSource(was); RunLoop.main.run(until: Date().addingTimeInterval(0.2))
let lh = (1...n).filter { head[$0] == nil }, lt = (1...n).filter { tail[$0] == nil }
let d = (1...n).compactMap { i in tail[i].map { ($0 - sent[i]!) * 1000 } }.sorted()
print("послано \(n), в начале нет \(lh.count) \(lh.prefix(12)), в конце нет \(lt.count) \(lt.prefix(12)), правок \(own), отключений \(disabled)" + String(format: ", путь мс: медиана %.1f, 99 %% %.1f, худшее %.1f", d[d.count/2], d[d.count*99/100], d.last!))
