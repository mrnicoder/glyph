import Core
import Foundation

struct Accuracy {
    var words = 0, wrong = 0, lines = 0, skipped = 0
    /// Ошибки в словах перед нажатием, которое пришлось между словами. Их правило не трогает намеренно.
    var barred = 0
    var samples: [String: Int] = [:]
    var percent: Double { 100 * Double(wrong) / Double(max(1, words)) }
}

/// Точность на реальном тексте, слово за словом.
/// `slip` — забывчивый человек: через сколько клавиш он меняет язык и на сколько клавиш опаздывает уведомление.
func measure(file: String, how: String, limit: Int, slip: (after: Int, late: Int)? = nil) -> Accuracy {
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
        var n = 0, bad = 0, sk = 0, untouched = 0
        var mine: [String: Int] = [:]
        for i in stride(from: w, to: lines.count, by: workers) {
            let line = lines[i]
            guard let first = line.utf16.lazy.compactMap(Typist.script).first else { continue }
            t.start(how == "right" || how == "terminal" ? first : first.other)
            guard slip.map({ t.slip(line, after: $0.after, late: $0.late) }) ?? t.type(line, switching: how == "right" || how == "terminal") else { sk += 1; continue }
            let a = line.split(separator: " ", omittingEmptySubsequences: false)
            let b = t.field.string.split(separator: " ", omittingEmptySubsequences: false)
            var at = 0
            for (x, y) in zip(a, b) {
                defer { at += x.utf16.count + 1 }
                guard x.utf16.contains(where: { Typist.script($0) != nil }) else { continue }
                n += 1
                if x != y, slip != nil, t.between.contains(where: { $0.contains(at) }) { untouched += 1 }
                if x != y { bad += 1; mine[(ProcessInfo.processInfo.environment["LINES"] == nil ? "" : "[\(line)] ") + "\(x) → \(y)", default: 0] += 1 }
            }
        }
        lock.lock()
        total.words += n; total.wrong += bad; total.skipped += sk; total.barred += untouched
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

/// Забывчивый человек против слепого набора: с нажатием сведений больше, поэтому ошибок не должно быть больше.
/// Порог — без слов, стоящих перед нажатием между словами: трогать их запрещено, верное «plan b» испортилось бы. Их доля показана отдельно.
/// `max` — свои пороги для k = 1…6, без них порог — ошибки слепого набора.
func slips(file: String, limit: Int, show: Int, max own: [Double]? = nil) -> Bool {
    let blind = measure(file: file, how: "wrong", limit: limit)
    print(String(format: "%@, %d слов: вслепую не исправлено %.3f %%; через дробь — уведомление опоздало на 0 / 1 / 2 клавиши", URL(fileURLWithPath: file).lastPathComponent, blind.words, blind.percent))
    var ok = blind.words > 0
    for k in 1...6 {
        let r = (0...2).map { measure(file: file, how: "wrong", limit: limit, slip: (k, $0)) }
        func share(_ n: (Accuracy) -> Int) -> [Double] { r.map { 100 * Double(n($0)) / Double(max(1, $0.words)) } }
        func text(_ v: [Double]) -> String { v.map { String(format: "%.3f", $0) }.joined(separator: " / ") + " %" }
        let decided = share { $0.wrong - $0.barred }, all = share(\.wrong)
        let good = r.allSatisfy { $0.words > 0 } && decided.allSatisfy { $0 <= own?[k - 1] ?? blind.percent }
        if !good { ok = false }
        print("\(good ? "✓" : "✗") ⌘Space после \(k) клавиш: \(text(decided))\(own.map { String(format: " при пороге %.2f", $0[k - 1]) } ?? ""); вместе со словами перед нажатием: \(text(all))\(all.allSatisfy { $0 <= blind.percent } ? "" : ", выше слепого")")
        if show > 0 { for (late, x) in r.enumerated() { print("    \(late): " + x.samples.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(show).map { "\($0.key) ×\($0.value)" }.joined(separator: " | ")) } }
    }
    return ok
}
