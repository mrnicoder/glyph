import Core
import Foundation

/// Порог точности: код 1, если движок стал хуже. Числа — нынешний результат с небольшим запасом.
func gate() {
    let t0 = Date()
    var failed = false
    func check(_ name: String, _ got: Double, max: Double, _ unit: String, _ detail: String = "") {
        if got > max { failed = true }
        print(String(format: "%@ %@: %.3f %@ при пороге %.3f%@", got > max ? "✗" : "✓", name, got, unit, max, got > max && !detail.isEmpty ? "\n    " + detail : ""))
    }
    func top(_ s: [String: Int]) -> String { s.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(12).map { "\($0.key) ×\($0.value)" }.joined(separator: " | ") }

    for (file, how, max) in [("chat", "right", 0.0), ("chat", "wrong", 0.6), ("english", "right", 0.0), ("english", "wrong", 0.0), ("terminal", "terminal", 0.0), ("code", "right", 0.0)] {
        let r = measure(file: root.appendingPathComponent("exam/\(file).txt").path, how: how, limit: .max)
        if r.words == 0 { failed = true }
        check("\(file) \(how), \(r.words) слов", r.percent, max: max, "%", top(r.samples))
    }
    // Фразы на двух языках сразу. Пороги — нынешний результат с запасом в одно слово.
    for (how, max, links) in [("right", 0.0, [Lang.ru: 0.0, .en: 0.0]), ("wrong", 1.95, [.ru: 4.77, .en: 5.18]), ("own", 2.2, [.ru: 5.45, .en: 6.9])] {
        let r = measure(file: root.appendingPathComponent("exam/mixed.txt").path, how: how, limit: .max)
        if r.words == 0 || r.links.values.contains(where: { $0.count == 0 }) { failed = true }
        check("mixed \(how), \(r.words) слов", r.percent, max: max, "%", top(r.samples))
        for (l, name) in [(Lang.ru, "русские"), (.en, "английские")] { check("mixed \(how), короткие \(name), \(r.links[l]!.count)", r.linkPercent(l), max: links[l]!, "%") }
    }
    for (l, name, max) in [(Lang.ru, "русские", 0.1), (.en, "английские", 0.07)] {
        let t = tails(l, caution: Engine.midWordCaution, words: 4000)
        if t.count == 0 { failed = true }
        check("\(name) концы слов, \(t.count)", 100 * Double(t.bad) / Double(t.count), max: max, "%", top(t.samples))
    }
    if !toggle(show: 3) { failed = true }
    // Цель — не хуже слепого набора (selftest slip); здесь нынешний результат с запасом в одно слово из 541.
    if !slips(file: root.appendingPathComponent("exam/chat.txt").path, limit: .max, show: 0, max: [0, 0.93, 0.74, 0.74, 0.93, 1.67]) { failed = true }
    // Посторонняя нагрузка только замедляет, поэтому берётся лучший из трёх замеров.
    let runs = (0..<3).map { _ in timing() }
    check("медиана нажатия", runs.map(\.median).min()!, max: 1.5, "мкс")
    check("99 % нажатий", runs.map(\.p99).min()!, max: 5, "мкс")
    print(String(format: "%@, %.1f с", failed ? "✗ порог не пройден" : "✓ порог пройден", Date().timeIntervalSince(t0)))
    exit(failed ? 1 : 0)
}
