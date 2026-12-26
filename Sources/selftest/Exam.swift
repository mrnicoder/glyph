import Core
import Foundation

struct Accuracy {
    var words = 0, wrong = 0, lines = 0, skipped = 0
    var samples: [String: Int] = [:]
    /// Короткие слова между словами другого языка, по их языку: «docker и redis», «слово in текст».
    var links: [Lang: (count: Int, bad: Int)] = [.ru: (0, 0), .en: (0, 0)]
    func linkPercent(_ l: Lang) -> Double { 100 * Double(links[l]!.bad) / Double(max(1, links[l]!.count)) }
    var percent: Double { 100 * Double(wrong) / Double(max(1, words)) }
}

/// Строки файла без пояснений; знаки, которых нет на клавиатуре, заменены обычными.
func passages(_ file: String) -> [String] {
    try! String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
        .map { l in String(l.map { ["\u{a0}": " ", "—": "-", "–": "-", "«": "\"", "»": "\"", "’": "'", "“": "\"", "”": "\"", "…": "."][$0] ?? $0 }) }
}

/// Точность на реальном тексте, слово за словом.
/// `how`: right — человек сам меняет язык; wrong, blind — вслепую, начиная с чужой раскладки; own — вслепую, начиная с раскладки первого слова.
/// `slip` — забывчивый человек: через сколько клавиш он меняет язык и на сколько клавиш опаздывает уведомление.
func measure(file: String, how: String, limit: Int, slip: (after: Int, late: Int)? = nil) -> Accuracy {
    var lines = passages(file)
    if lines.count > limit {
        // равномерная выборка, всегда одна и та же
        let step = Double(lines.count) / Double(limit)
        lines = (0..<limit).map { lines[Int(Double($0) * step)] }
    }
    let workers = 4
    var total = Accuracy(lines: lines.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: workers) { w in
        let t = Typist(model: model, layouts: layouts, start: .en)
        if how == "terminal" { t.engine.mode = .toLatinOnly }
        var n = 0, bad = 0, sk = 0
        var mine: [String: Int] = [:], links = Accuracy().links
        for i in stride(from: w, to: lines.count, by: workers) {
            let line = lines[i]
            guard let first = line.utf16.lazy.compactMap(Typist.script).first else { continue }
            t.start(["right", "terminal", "own"].contains(how) ? first : first.other)
            guard slip.map({ t.slip(line, after: $0.after, late: $0.late) }) ?? t.type(line, switching: how == "right" || how == "terminal") else { sk += 1; continue }
            let a = line.split(separator: " ", omittingEmptySubsequences: false)
            let b = t.field.string.split(separator: " ", omittingEmptySubsequences: false)
            let langs = a.map { $0.utf16.lazy.compactMap(Typist.script).first }
            for i in a.indices.dropFirst() {
                guard let l = langs[i], a[i].filter(\.isLetter).count <= 3, langs[i - 1] == l.other, i + 1 == a.count || langs[i + 1] == l.other else { continue }
                links[l]!.count += 1
                if !b.indices.contains(i) || a[i] != b[i] { links[l]!.bad += 1 }
            }
            for (x, y) in zip(a, b) {
                guard x.utf16.contains(where: { Typist.script($0) != nil }) else { continue }
                n += 1
                if x != y { bad += 1; mine[(ProcessInfo.processInfo.environment["LINES"] == nil ? "" : "[\(line)] ") + "\(x) → \(y)", default: 0] += 1 }
            }
        }
        lock.lock()
        total.words += n; total.wrong += bad; total.skipped += sk;
        for (l, v) in links { total.links[l]!.count += v.count; total.links[l]!.bad += v.bad }
        for (k, v) in mine { total.samples[k, default: 0] += v }
        lock.unlock()
    }
    return total
}

func exam(file: String, how: String, limit: Int, show: Int) {
    let r = measure(file: file, how: how, limit: limit)
    let name = URL(fileURLWithPath: file).lastPathComponent
    let title = ["right": "верная раскладка, испорчено", "wrong": "неверная раскладка, не исправлено", "blind": "вслепую, не исправлено", "own": "вслепую с раскладки первого слова, испорчено", "terminal": "терминал, испорчено"][how]!
    print(String(format: "%@ · %@: %d из %d слов (%.3f %%), строк %d, пропущено %d", name, title, r.wrong, r.words, r.percent, r.lines, r.skipped))
    for (l, title) in [(Lang.ru, "русские"), (.en, "английские")] where r.links[l]!.count > 0 {
        print(String(format: "   короткие %@ между словами другого языка: испорчено %d из %d (%.1f %%)", title, r.links[l]!.bad, r.links[l]!.count, r.linkPercent(l)))
    }
    if show > 0 {
        let top = r.samples.sorted { $0.value > $1.value }.prefix(show)
        print("   " + top.map { "\($0.key)\($0.value > 1 ? " ×\($0.value)" : "")" }.joined(separator: " | "))
    }
}

/// Забывчивый человек против слепого набора: с нажатием сведений больше, поэтому ошибок не должно быть больше.
/// Считаются все слова, и те, сразу после которых пришлось нажатие.
/// `max` — свои пороги для k = 1…6, без них порог — ошибки слепого набора.
func slips(file: String, limit: Int, show: Int, max own: [Double]? = nil) -> Bool {
    let blind = measure(file: file, how: "wrong", limit: limit)
    print(String(format: "%@, %d слов: вслепую не исправлено %.3f %%; через дробь — уведомление опоздало на 0 / 1 / 2 клавиши", URL(fileURLWithPath: file).lastPathComponent, blind.words, blind.percent))
    var ok = blind.words > 0
    for k in 1...6 {
        let r = (0...2).map { measure(file: file, how: "wrong", limit: limit, slip: (k, $0)) }
        let good = r.allSatisfy { $0.words > 0 && $0.percent <= own?[k - 1] ?? blind.percent }
        if !good { ok = false }
        print("\(good ? "✓" : "✗") ⌘Space после \(k) клавиш: \(r.map { String(format: "%.3f", $0.percent) }.joined(separator: " / ")) %\(own.map { String(format: " при пороге %.2f", $0[k - 1]) } ?? "")")
        if show > 0 { for (late, x) in r.enumerated() { print("    \(late): " + x.samples.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(show).map { "\($0.key) ×\($0.value)" }.joined(separator: " | ")) } }
    }
    return ok
}
