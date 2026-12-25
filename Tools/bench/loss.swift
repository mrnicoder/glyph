// loss <pid программы Glyph> [keep] [zero]: ждёт, пока она включит перехват, и сразу печатает.
// Считает нажатия в начале и в конце цепочки. Все тестовые и ответные нажатия гасятся в конце: ни одно не доходит до программ.
import AppKit
import Carbon
setvbuf(stdout, nil, _IOLBF, 0)
let T: Int64 = 0x5445_5354, O: Int64 = 0x544D_424C
var head: [Int64: Double] = [:], tail: [Int64: Double] = [:], foreign = 0, own = 0, disabled = 0
func now() -> Double { ProcessInfo.processInfo.systemUptime }
func fail(_ s: String) -> Never { print(s); exit(1) }

guard let pid = CommandLine.arguments.dropFirst().compactMap({ pid_t($0) }).first else { fail("Нужен pid программы Glyph") }
// Время запуска считается от старта самой программы: под нагрузкой эта проверка и сама начинается не сразу.
var info = proc_bsdinfo()
guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout.size(ofValue: info))) > 0 else { fail("Glyph не запущен") }
let born = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6
func age() -> Double { Date().timeIntervalSince1970 - born }
func listens() -> Bool {
  var n: UInt32 = 0; CGGetEventTapList(0, nil, &n)
  var v = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(n)); CGGetEventTapList(n, &v, &n)
  return v.prefix(Int(n)).contains { $0.tappingProcess == pid && $0.enabled && $0.eventsOfInterest & 1 << 10 != 0 && $0.options == .defaultTap }
}
while !listens() { if age() > 90 { fail("Glyph не включился за 90 с") }; usleep(50_000) }
let started = age()
// Печатать, только когда человек 5 с ничего не трогал и защита ввода выключена.
var secureSince: Double?
while true {
  if IsSecureEventInputEnabled() {
    let since = secureSince ?? now(); secureSince = since
    if now() - since > 60 { fail("Защита ввода не выключилась за 60 с") }
  } else {
    secureSince = nil
    if CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) >= 5 { break }
  }
  usleep(50_000)
}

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
let src = CGEventSource(stateID: .privateState); if CommandLine.arguments.contains("zero") { src?.localEventsSuppressionInterval = 0 }
var n: Int64 = 0, sent: [Int64: Double] = [:], stop: String?
func check() {
  if stop == nil, foreign > 0 { stop = "вы что-то нажали, стоп" }
  if stop == nil, IsSecureEventInputEnabled() { stop = "помешала защита ввода, повторите" }
}
func pause(_ s: Double) {
  let end = now() + s
  repeat { RunLoop.main.run(until: Date().addingTimeInterval(min(0.025, max(0, end - now())))); check() } while now() < end
}
check()
typing: for _ in 0..<5 {
  TISSelectInputSource(keep ? was : abc); pause(0.35)
  for k in [5, 4, 11, 2, 17, 45, 49, 15, 3, 15, 49, 37, 17, 40, 3, 49] as [CGKeyCode] {
    if stop != nil { break typing }
    n += 1; for d in [true, false] { let e = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: d)!; e.flags = []; e.setIntegerValueField(.eventSourceUserData, value: n << 32 | T); if d { sent[n] = now() }; e.post(tap: .cgSessionEventTap) }
    pause(0.025) } }
// И после остановки: отправленное должно дойти до гасителя, а не до программ.
pause(1.5); TISSelectInputSource(was); RunLoop.main.run(until: Date().addingTimeInterval(0.2))
if let stop { fail(stop) }
let lh = (1...n).filter { head[$0] == nil }, lt = (1...n).filter { tail[$0] == nil }
let d = (1...n).compactMap { i in tail[i].map { ($0 - sent[i]!) * 1000 } }.sorted()
let path = d.isEmpty ? "" : String(format: ", путь мс: медиана %.1f, 99 %% %.1f, худшее %.1f", d[d.count/2], d[d.count*99/100], d.last!)
print("послано \(n), в начале нет \(lh.count) \(lh.prefix(12)), в конце нет \(lt.count) \(lt.prefix(12)), правок \(own), отключений \(disabled)" + path + String(format: ", запуск %.1f с", started))
exit(own > 0 && lh.isEmpty && lt.isEmpty && disabled == 0 ? 0 : 1)
