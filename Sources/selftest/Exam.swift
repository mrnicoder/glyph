import Core
import Foundation

struct Accuracy {
    var words = 0, wrong = 0, lines = 0, skipped = 0
    var samples: [String: Int] = [:]
    var percent: Double { 100 * Double(wrong) / Double(max(1, words)) }
}

/// Точность на реальном тексте, слово за словом.
func measure(file: String, how: String, limit: Int) -> Accuracy {
    var lines = try! String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") }
    if lines.count > limit {
        // равномерная выборка, всегда одна и та же
        let step = Double(lines.count) / Double(limit)
        lines = (0..<limit).map { lines[Int(Double($0) * step)] }
    }
    lines = lines.map { l in String(l.map { ["\u{a0}": " ", "—": "-", "–": "-", "«": "\"", "»": "\"", "’": "'", "“": "\"", "”": "\"", "…": "."][$0] ?? $0 }) }
    let workers = 4
    var total = Accuracy(lines: lines.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: workers) { w in
        let t = Typist(model: model, layouts: layouts, start: .en)
        if how == "terminal" { t.engine.mode = .toLatinOnly }
        var n = 0, bad = 0, sk = 0
        var mine: [String: Int] = [:]
        for i in stride(from: w, to: lines.count, by: workers) {
            let line = lines[i]
            guard let first = line.utf16.lazy.compactMap(Typist.script).first else { continue }
            t.start(how == "right" || how == "terminal" ? first : first.other)
            guard t.type(line, switching: how == "right" || how == "terminal") else { sk += 1; continue }
            let a = line.split(separator: " ", omittingEmptySubsequences: false)
            let b = t.field.string.split(separator: " ", omittingEmptySubsequences: false)
            for (x, y) in zip(a, b) where x.utf16.contains(where: { Typist.script($0) != nil }) {
                n += 1
                if x != y { bad += 1; mine[(ProcessInfo.processInfo.environment["LINES"] == nil ? "" : "[\(line)] ") + "\(x) → \(y)", default: 0] += 1 }
            }
        }
        lock.lock()
        total.words += n; total.wrong += bad; total.skipped += sk
        for (k, v) in mine { total.samples[k, default: 0] += v }
        lock.unlock()
    }
    return total
}

func exam(file: String, how: String, limit: Int, show: Int) {
    let r = measure(file: file, how: how, limit: limit)
    let name = URL(fileURLWithPath: file).lastPathComponent
    let title = ["right": "верная раскладка, испорчено", "wrong": "неверная раскладка, не исправлено", "blind": "вслепую, не исправлено", "terminal": "терминал, испорчено"][how]!
    print(String(format: "%@ · %@: %d из %d слов (%.3f %%), строк %d, пропущено %d", name, title, r.wrong, r.words, r.percent, r.lines, r.skipped))
    if show > 0 {
        let top = r.samples.sorted { $0.value > $1.value }.prefix(show)
        print("   " + top.map { "\($0.key)\($0.value > 1 ? " ×\($0.value)" : "")" }.joined(separator: " | "))
    }
}
