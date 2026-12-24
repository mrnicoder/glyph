import Core
import Foundation

/// Воспроизводимые «случайные» числа: у одного зерна всегда одна последовательность.
struct LCG: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s ^ (s >> 31) }
}

/// Слова словаря из одних букв. `rank` — насколько слово редкое: 1 — самые частые.
func dictionary(_ l: Lang, rank: Int, _ lengths: ClosedRange<Int>) -> [[UInt16]] {
    try! String(contentsOf: root.appendingPathComponent(l == .ru ? "Data/ru.words" : "Data/en.words"), encoding: .utf8).split(separator: "\n").compactMap { line in
        let p = line.split(separator: "\t"), u = Array(p[0].utf16)
        return Int(p[1])! <= rank && lengths.contains(u.count) && u.allSatisfy { LanguageModel.letter($0, l) != 0 } ? u : nil
    }
}
/// Равномерная выборка, всегда одна и та же.
func sample<T>(_ a: [T], _ n: Int) -> [T] { a.count <= n ? a : (0..<n).map { a[$0 * a.count / n] } }

/// Человек щёлкнул внутрь слова и дописал его конец в верной раскладке: сколько концов испорчено.
/// `next` — после конца слова набирается ещё одно верное слово.
func tails(_ l: Lang, caution: Float, words limit: Int, next: Bool = false) -> (count: Int, bad: Int, samples: [String: Int]) {
    let words = sample(dictionary(l, rank: 4, 5...14), limit), common = dictionary(l, rank: 2, 1...14)
    var g = LCG(s: 7), n = 0, bad = 0, samples: [String: Int] = [:]
    let t = Typist(model: model, layouts: layouts, start: l)
    for w in words {
        for cut in 1..<w.count {
            var part = Array(w[cut...])
            if next { part += [32] + common.randomElement(using: &g)! }
            t.start(l, caution: caution)
            for c in part { if c == 32 { t.space() } else { let k = t.keys[l]![c]!; t.press(k.code, shift: k.shift) } }
            t.space()
            n += 1
            if t.field.text.dropLast() != part[...] { bad += 1; samples[String(utf16CodeUnits: part, count: part.count), default: 0] += 1 }
        }
    }
    return (n, bad, samples)
}

/// Цена осторожности: сколько первых слов, набранных не в той раскладке, осталось неисправленными. По длинам, 1…14 букв.
/// `next` — вслед за первым словом набрано второе, и оно может исправить первое задним числом.
func firstWords(_ l: Lang, caution: Float, next: Bool) -> [(count: Int, bad: Int)] {
    let all = dictionary(l, rank: 3, 1...14), common = dictionary(l, rank: 2, 1...14)
    var g = LCG(s: 11)
    let t = Typist(model: model, layouts: layouts, start: l.other)
    return (1...14).map { length in
        var n = 0, bad = 0
        for w in sample(all.filter { $0.count == length }, 400) {
            for _ in 0..<(next ? 5 : 1) {
                let text = next ? w + [32] + common.randomElement(using: &g)! : w
                t.start(l.other, caution: caution)
                for c in text { if c == 32 { t.space() } else { let k = t.keys[l]![c]!; t.press(k.code, shift: k.shift) } }
                t.space()
                n += 1
                if t.field.text.prefix(w.count) != w[...] { bad += 1 }
            }
        }
        return (n, bad)
    }
}

/// Таблица для выбора осторожности: испорченные концы слов и цена.
func price(_ caution: Float) {
    for l in [Lang.ru, .en] {
        for next in [false, true] {
            let t = tails(l, caution: caution, words: 4000, next: next)
            let f = firstWords(l, caution: caution, next: next)
            print(String(format: "%@ осторожность %.1f%@: испорчено концов %.3f %% (%d из %d); не исправлено по длинам 1…14, %%: ", l == .ru ? "рус." : "англ.", caution, next ? ", два слова" : "", 100 * Double(t.bad) / Double(t.count), t.bad, t.count)
                  + f.map { String(format: "%.1f", 100 * Double($0.bad) / Double(max(1, $0.count))) }.joined(separator: " "))
            print("   " + t.samples.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(18).map { "\($0.key)×\($0.value)" }.joined(separator: " "))
        }
    }
}
