// Проверки движка.
//   selftest units                         — сценарии
//   selftest exam <файл> <как> [строк] [n]  — точность на тексте; как: right | wrong | blind | own
//   selftest price [осторожность]          — концы слов после щелчка: сколько испорчено и чего стоит осторожность
//   selftest gate                          — порог точности и скорости: код 1, если стало хуже
//   selftest toggle [n] [файл]             — смена языка посреди слова: сколько слов испорчено, с n примерами; из файла — смешанные и незнакомые слова
//   selftest slip <файл> [строк] [n]        — человек забывает сменить язык и жмёт ⌘Space через 1…6 клавиш: сколько слов испорчено
//   selftest human <файл> [зерно]           — набор целого файла, как у живого человека: забывает и поздно меняет язык, опечатывается, стирает
//   selftest speed                         — время на одно нажатие
//   selftest fuzz <секунд> <зерно>         — случайные действия, сверка экрана с памятью
//   selftest try "<текст>"                 — показать, что получится при наборе вслепую с неверной раскладкой
import Core
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
_ = layouts   // раскладки читаются из главного потока
_ = layoutsMac
let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "units" {
case "exam": exam(file: args[2], how: args[3], limit: args.count > 4 ? Int(args[4])! : .max, show: args.count > 5 ? Int(args[5])! : 0)
case "try":
    for l in [Lang.en, .ru] {
        let t = Typist(model: model, layouts: layouts, start: l)
        t.start(l)
        _ = t.type(args[2], switching: false)
        print(l == .en ? "с английской:" : "с русской:   ", t.field.string)
    }
case "why":
    let d = Detector(model: model, layouts: layouts)
    for w in args.dropFirst(2) {
        for l in [Lang.en, .ru] {
            let keys = layouts[l].strokes(lang: l)
            let s = w.utf16.compactMap { keys[$0] }
            guard s.count == w.utf16.count else { continue }
            s.withUnsafeBufferPointer { p in
                let a = d.read(p, as: l, complete: true), b = d.read(p, as: l.other, complete: true)
                let v = d.judge(p, current: l, extra: 0), e = d.judgeEarly(p, current: l, extra: 0)
                let other = String(utf16CodeUnits: s.map { layouts.char($0, l.other) }, count: s.count)
                print(String(format: "%@ %.1f%@ ↔ %@ %.1f%@  перевес %.1f, нужно %.1f%@; на ходу %.1f из %.1f", w, a.bits, a.known ? "✓" : "", other, b.bits, b.known ? "✓" : "", v.delta, v.needed, v.convert ? " → ИСПРАВИТЬ" : "", e.delta, e.needed))
            }
        }
    }
case "twins":
    // Пары, где одни и те же клавиши дают известное слово в обоих языках.
    let d = Detector(model: model, layouts: layouts)
    let keys = layouts.ru.strokes(lang: .ru)
    var rows: [(Float, String)] = []
    for line in try! String(contentsOf: root.appendingPathComponent("Data/ru.words"), encoding: .utf8).split(separator: "\n") {
        let w = line.split(separator: "\t")[0]
        if w.contains("ё") { continue }
        let s = w.utf16.compactMap { keys[$0] }
        guard s.count == w.utf16.count, s.allSatisfy({ LanguageModel.letter(layouts.char($0, .en), .en) != 0 }) else { continue }
        s.withUnsafeBufferPointer { p in
            let r = d.read(p, as: .ru, complete: true), e = d.read(p, as: .en, complete: true)
            guard r.known, e.known, min(r.bits, e.bits) < 15.5, max(r.bits, e.bits) < 30 else { return }
            let a = d.judge(p, current: .ru, extra: 0).convert, b = d.judge(p, current: .en, extra: 0).convert
            let other = String(utf16CodeUnits: s.map { layouts.char($0, .en) }, count: s.count)
            rows.append((min(r.bits, e.bits), "\(w)\(a ? ">" : "")/\(other)\(b ? ">" : "") \(Int(r.bits.rounded())):\(Int(e.bits.rounded()))"))
        }
    }
    print(rows.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: "  "))
case "gate": gate()
case "toggle": exit(toggle(show: args.count > 2 ? Int(args[2])! : 0, file: args.count > 3 ? args[3] : nil) ? 0 : 1)
case "slip": exit(slips(file: args[2], limit: args.count > 3 ? Int(args[3])! : .max, show: args.count > 4 ? Int(args[4])! : 0) ? 0 : 1)
case "human": exit(human(file: args[2], seed: args.count > 3 ? UInt64(args[3])! : 1) ? 0 : 1)
case "price": price(args.count > 2 ? Float(args[2])! : Engine.midWordCaution)
case "random": random()
case "speed": speed()
case "fuzz": fuzz(seconds: Double(args[2])!, seed: UInt64(args[3])!)
default: units()
}
