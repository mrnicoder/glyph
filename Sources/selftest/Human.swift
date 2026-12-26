import Core
import Foundation

/// Набор целого файла, как у живого человека: язык он то забывает сменить, то меняет вовремя, то спохватывается через несколько клавиш,
/// а ещё опечатывается и стирает. Память движка между предложениями не сбрасывается.
struct Live {
    var words = 0, wrong = 0
    /// Слова, начатые в верной раскладке и без смены языка внутри: ошибка в них — вина Glyph.
    var right = 0, broken = 0
    /// Слова до трёх букв.
    var short = 0, shortWrong = 0
    var samples: [String: Int] = [:], spoiled: [String: Int] = [:]
    static func share(_ a: Int, _ n: Int) -> Double { 100 * Double(a) / Double(max(1, n)) }
    static func += (a: inout Live, b: Live) {
        a.words += b.words; a.wrong += b.wrong; a.right += b.right; a.broken += b.broken; a.short += b.short; a.shortWrong += b.shortWrong
        a.samples.merge(b.samples, uniquingKeysWith: +); a.spoiled.merge(b.spoiled, uniquingKeysWith: +)
    }
}

/// Клавиши букв по рядам: соседняя — та, что рядом в ряду.
private let rows: [[UInt8]] = [[12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30], [0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39], [6, 7, 8, 9, 11, 45, 46, 43, 47]]
private func neighbour(_ code: UInt8, _ g: inout LCG) -> UInt8? {
    guard let row = rows.first(where: { $0.contains(code) }), let i = row.firstIndex(of: code) else { return nil }
    return [i - 1, i + 1].filter(row.indices.contains).map { row[$0] }.randomElement(using: &g)
}

extension Typist {
    /// Набирает `u`; `langs` — задуманный язык каждого знака, `starts` — начало его слова. Возвращает начала слов, набранных в верной раскладке.
    fileprivate func live(_ u: [UInt16], _ langs: [Lang], _ starts: [Int], _ g: inout LCG) -> Set<Int> {
        var right: Set<Int> = [], due: Int?
        func stroke(_ i: Int) {
            if starts[i] == i { if layout == langs[i] { right.insert(i) } else { right.remove(i) } }
            if u[i] == 32 { space() } else { let k = keys[langs[i]]![u[i]]!; press(k.code, shift: k.shift) }
        }
        for i in u.indices {
            if i == 0 || langs[i] != langs[i - 1] {
                switch Int.random(in: 0..<3, using: &g) {
                case 0: due = nil                                       // забыл совсем
                case 1: due = 0                                         // вовремя
                default: due = Int.random(in: 1...6, using: &g)         // спохватился
                }
            }
            if due == 0 {
                // Перед нажатием человек смотрит на экран: нужный язык уже включён — менять нечего.
                if layout != langs[i] { toggle(late: Int.random(in: 0...3, using: &g)); if starts[i] < i { right.remove(starts[i]) } }
                due = nil
            }
            due = due.map { $0 - 1 }
            guard Self.script(u[i]) != nil, Double.random(in: 0..<1, using: &g) < 0.025, let k = keys[langs[i]]![u[i]], let slip = neighbour(k.code, &g) else { stroke(i); continue }
            // Опечатка: лишняя буква или соседняя вместо нужной. Замечена через несколько клавиш, стёрта и набрана верно.
            let extra = Bool.random(using: &g), ahead = Int.random(in: 0...3, using: &g)
            let next = (i + 1..<u.count).prefix(ahead).prefix { langs[$0] == langs[i] }
            if extra { stroke(i) } else if starts[i] == i, layout != langs[i] { right.remove(i) }
            press(slip, shift: k.shift)
            next.forEach(stroke)
            backspace(next.count + 1)
            if !extra { stroke(i) }
        }
        arrive()
        return right
    }
}

/// Один прогон. nil — длина текста на экране не совпала с набранной, значит, буквы потеряны или удвоены.
func live(file: String, seed: UInt64) -> Live? {
    let known = [Lang.en: layouts.en.strokes(lang: .en), .ru: layouts.ru.strokes(lang: .ru)]
    /// Задуманный язык каждого знака и начало его слова.
    func plan(_ u: [UInt16]) -> (langs: [Lang], starts: [Int]) {
        var intent = u.lazy.compactMap(Typist.script).first ?? .ru, start = 0, langs: [Lang] = [], starts: [Int] = []
        for i in u.indices {
            if i == 0 || u[i - 1] == 32 { start = i; intent = u[i...].prefix { $0 != 32 }.lazy.compactMap(Typist.script).first ?? intent }
            if let l = Typist.script(u[i]) { intent = l }
            langs.append(intent); starts.append(start)
        }
        return (langs, starts)
    }
    let lines = passages(file).filter { let u = Array($0.utf16), p = plan(u); return u.indices.allSatisfy { u[$0] == 32 || known[p.langs[$0]]![u[$0]] != nil } }
    let u = Array((lines.joined(separator: " ") + " ").utf16), (langs, starts) = plan(u)
    guard let first = langs.first else { return Live() }
    var g = LCG(s: seed)
    for _ in 0..<8 { _ = g.next() }                                     // у близких зёрен первые числа похожи
    let t = Typist(model: model, layouts: layouts, start: first)
    t.start(first)
    let right = t.live(u, langs, starts, &g), got = t.field.text
    guard got.count == u.count else { return nil }
    var r = Live(), at = 0
    for word in u.split(separator: 32, omittingEmptySubsequences: false) {
        defer { at += word.count + 1 }
        guard word.contains(where: { Typist.script($0) != nil }) else { continue }
        let shown = got[at..<at + word.count], bad = !shown.elementsEqual(word), letters = word.filter { Typist.script($0) != nil }.count
        r.words += 1
        if letters <= 3 { r.short += 1; if bad { r.shortWrong += 1 } }
        if right.contains(at) { r.right += 1 }
        guard bad else { continue }
        let sample = String(decoding: word, as: UTF16.self) + " → " + String(decoding: shown, as: UTF16.self)
        r.wrong += 1; r.samples[sample, default: 0] += 1
        if right.contains(at) { r.broken += 1; r.spoiled[sample, default: 0] += 1 }
    }
    return r
}

func top(_ s: [String: Int], _ n: Int) -> String { s.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(n).map { "\($0.key) ×\($0.value)" }.joined(separator: " | ") }

/// false — буквы потеряны или в файле нет слов.
func human(file: String, seed: UInt64) -> Bool {
    guard let r = live(file: file, seed: seed), r.words > 0 else { print("✗ набрано и показано разное число знаков, или слов нет"); return false }
    print(String(format: "%@, зерно %llu: неверных слов %d из %d (%.3f %%)", URL(fileURLWithPath: file).lastPathComponent, seed, r.wrong, r.words, Live.share(r.wrong, r.words)))
    print(String(format: "   набраны верно, испорчены Glyph: %d из %d (%.3f %%): %@", r.broken, r.right, Live.share(r.broken, r.right), top(r.spoiled, 30)))
    print(String(format: "   короткие, до трёх букв: %d из %d (%.3f %%)", r.shortWrong, r.short, Live.share(r.shortWrong, r.short)))
    print("   " + top(r.samples, 30))
    return true
}
