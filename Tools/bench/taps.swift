import CoreGraphics
var n: UInt32 = 0; CGGetEventTapList(0, nil, &n); var t = [CGEventTapInformation](repeating: .init(), count: Int(n)); CGGetEventTapList(n, &t, &n)
let p = Int32(CommandLine.arguments[1])!
for x in t where x.tappingProcess == p { print("перехват:", x.options == .defaultTap ? "активный" : "наблюдающий", "включён:", x.enabled, "маска:", String(x.eventsOfInterest, radix: 2), "задержка мкс средняя/макс:", x.avgUsecLatency, x.maxUsecLatency) }
print("перехватов у Glyph:", t.filter { $0.tappingProcess == p }.count)
