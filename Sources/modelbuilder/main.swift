// Собирает двоичную модель из текстовых списков слов.
//   modelbuilder <папка Data> <выходной файл>
//
// Data/{ru,en}.words   — слово <tab> уровень <tab> место: слова из словаря macOS
// Data/{ru,en}.common  — выверенные вручную частоты: строка «= 0.001», затем слова этой частоты
import Core
import Foundation

let dataDir = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])

func letters(_ w: Substring, _ l: Lang) -> [UInt8]? {
    var out: [UInt8] = []
    for c in w.utf16 {
        let i = c == 0x27 && l == .en ? LanguageModel.apostrophe : LanguageModel.letter(c, l)
        if i == 0 { return nil }
        out.append(i)
    }
    return out.isEmpty ? nil : out
}

func build(_ l: Lang) -> (ngram: [UInt8], log2: Int, tags: [UInt32], word: [UInt8], prefix: [UInt8], words: Int) {
    let name = l == .en ? "en" : "ru"
    var freq: [[UInt8]: Double] = [:]

    // 1. Слова системного словаря. Чем короче начало, на котором система впервые предложила слово, тем оно чаще.
    let base: [Int: Double] = [1: 1.2e-4, 2: 2.2e-5, 3: 4e-6, 4: 1e-6, 5: 4e-7, 6: 2e-7, 7: 1.5e-7, 8: 2e-8, 9: 1.2e-7]
    let words = try! String(contentsOf: dataDir.appendingPathComponent("\(name).words"), encoding: .utf8)
    for line in words.split(separator: "\n") {
        let f = line.split(separator: "\t")
        guard f.count == 3, let w = letters(f[0], l), let d = Int(f[1]), let r = Double(f[2]) else { continue }
        // Одиночные буквы и редкие двухбуквенные сочетания словарь принимает без разбора — их задаёт ручной список.
        if w.count == 1 { continue }
        let p = (base[d] ?? 1e-7) / (1 + r / 6) * (w.count == 2 && d >= 3 ? 0.1 : 1)
        freq[w] = max(freq[w] ?? 0, p)
    }
    // 2. Ручной список важнее: он задаёт частоты точно.
    var p = 1e-6
    var given: [[UInt8]: Double] = [:]
    let common = try! String(contentsOf: dataDir.appendingPathComponent("\(name).common"), encoding: .utf8)
    for line in common.split(separator: "\n") {
        if line.hasPrefix("#") { continue }
        if line.hasPrefix("=") { p = Double(line.dropFirst().trimmingCharacters(in: .whitespaces))!; continue }
        for w in line.lowercased().split(separator: " ") { if let v = letters(w, l) { given[v] = max(given[v] ?? 0, p) } }
    }

    for (w, q) in given { freq[w] = q }

    // 3. Хеш-таблица слов и начал слов.
    let total = freq.values.reduce(0, +)
    struct Entry { var word = 0.0; var prefix = 0.0 }
    var table: [UInt64: Entry] = [:]
    table.reserveCapacity(freq.count * 2)
    for (w, f) in freq {
        let q = f / total
        var h = LanguageModel.hashSeed
        for (i, x) in w.enumerated() {
            h = LanguageModel.hashStep(h, x)
            if i < LanguageModel.maxPrefix { table[h, default: Entry()].prefix += q }
        }
        table[h, default: Entry()].word += q
    }
    var log2 = 16
    while Double(table.count) > 0.62 * Double(1 << log2) { log2 += 1 }
    let n = 1 << log2
    var tags = [UInt32](repeating: 0, count: n)
    var word = [UInt8](repeating: LanguageModel.absent, count: n)
    var prefix = [UInt8](repeating: LanguageModel.absent, count: n)
    func q8(_ p: Double) -> UInt8 { p <= 0 ? LanguageModel.absent : UInt8(min(254, max(0, (-Foundation.log2(p) * 8).rounded()))) }
    for (h, e) in table {
        let f = LanguageModel.finish(h)
        let tag = UInt32(truncatingIfNeeded: f >> 32) | 1
        var i = Int(truncatingIfNeeded: f) & (n - 1)
        while tags[i] != 0 { precondition(tags[i] != tag, "совпадение хешей"); i = (i + 1) & (n - 1) }
        tags[i] = tag; word[i] = q8(e.word); prefix[i] = q8(e.prefix)
    }

    // 4. Вероятности четвёрок букв со сглаживанием по более коротким сочетаниям.
    let s = LanguageModel.alphabetSize(l)
    var c4 = [Double](repeating: 0, count: s * s * s * s), c3 = [Double](repeating: 0, count: s * s * s)
    var c2 = [Double](repeating: 0, count: s * s), c1 = [Double](repeating: 0, count: s)
    for (w, f) in freq {
        if w.count < 2 { continue }
        let weight = pow(f / 1e-7, 0.35)
        var a = 0, b = 0, c = 0
        for x in w + [0] {
            let d = Int(x)
            c4[((a * s + b) * s + c) * s + d] += weight
            c3[(b * s + c) * s + d] += weight
            c2[c * s + d] += weight
            c1[d] += weight
            a = b; b = c; c = d
        }
    }
    var ngram = [UInt8](repeating: 0, count: s * s * s * s)
    let sum1 = c1.reduce(0, +)
    let p1 = c1.map { ($0 + 0.5) / (sum1 + 0.5 * Double(s)) }
    var p2 = [Double](repeating: 0, count: s * s)
    for c in 0..<s {
        let t = (0..<s).reduce(0) { $0 + c2[c * s + $1] }
        for d in 0..<s { p2[c * s + d] = (c2[c * s + d] + 8 * p1[d]) / (t + 8) }
    }
    var p3 = [Double](repeating: 0, count: s * s * s)
    for b in 0..<s { for c in 0..<s {
        let k = (b * s + c) * s
        let t = (0..<s).reduce(0) { $0 + c3[k + $1] }
        for d in 0..<s { p3[k + d] = (c3[k + d] + 8 * p2[c * s + d]) / (t + 8) }
    } }
    for a in 0..<s { for b in 0..<s { for c in 0..<s {
        let k = ((a * s + b) * s + c) * s
        let t = (0..<s).reduce(0) { $0 + c4[k + $1] }
        for d in 0..<s {
            let q = (c4[k + d] + 8 * p3[(b * s + c) * s + d]) / (t + 8)
            ngram[k + d] = UInt8(min(255, max(0, (-Foundation.log2(q) * 16).rounded())))
        }
    } } }
    return (ngram, log2, tags, word, prefix, freq.count)
}

var results: [Lang: (ngram: [UInt8], log2: Int, tags: [UInt32], word: [UInt8], prefix: [UInt8], words: Int)] = [:]
let lock = NSLock()
DispatchQueue.concurrentPerform(iterations: 2) { i in
    let l: Lang = i == 0 ? .en : .ru
    let r = build(l)
    lock.lock(); results[l] = r; lock.unlock()
}

var header = [UInt32](repeating: 0, count: 16)
header[0] = LanguageModel.magic; header[1] = LanguageModel.version
var body = Data(count: 64)
func append(_ bytes: UnsafeRawBufferPointer) -> UInt32 {
    while body.count % 16 != 0 { body.append(0) }
    let at = UInt32(body.count)
    body.append(contentsOf: bytes)
    return at
}
for (l, at) in [(Lang.en, 3), (Lang.ru, 9)] {
    let r = results[l]!
    header[at] = UInt32(LanguageModel.alphabetSize(l))
    header[at + 1] = r.ngram.withUnsafeBytes(append)
    header[at + 2] = UInt32(r.log2)
    header[at + 3] = r.tags.withUnsafeBytes(append)
    header[at + 4] = r.word.withUnsafeBytes(append)
    header[at + 5] = r.prefix.withUnsafeBytes(append)
}
header[2] = UInt32(body.count)
header.withUnsafeBytes { body.replaceSubrange(0..<64, with: $0) }
try! body.write(to: output)
print("Модель: русских слов \(results[.ru]!.words), английских \(results[.en]!.words), размер \(body.count / 1024) КБ")
