import CoreGraphics
import Foundation
// каждые 50 мс забирает у macOS измеренную ею задержку активного перехвата
let p = Int32(CommandLine.arguments[1])!, end = Date().addingTimeInterval(Double(CommandLine.arguments[2])!)
var avg: [Float] = [], top: Float = 0
while Date() < end { var n: UInt32 = 0; CGGetEventTapList(0, nil, &n); var t = [CGEventTapInformation](repeating: .init(), count: Int(n)); CGGetEventTapList(n, &t, &n)
  for x in t.prefix(Int(n)) where x.tappingProcess == p && x.options == .defaultTap && x.maxUsecLatency > 0 { if avg.last != x.avgUsecLatency { avg.append(x.avgUsecLatency) }; top = max(top, x.maxUsecLatency) }
  usleep(50_000) }
avg.sort(); if avg.isEmpty { print("замеров нет") } else { print(String(format: "замеров %d, медиана %.0f мкс, 95 %% до %.0f мкс, худшее %.0f мкс", avg.count, avg[avg.count/2], avg[avg.count*95/100], top)) }
