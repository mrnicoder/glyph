import Foundation

/// Насколько строка похожа на слово данного языка, в битах: меньше — правдоподобнее.
///
/// Два источника, берётся лучший:
///  • словарь с частотами (хеш-таблица слов и их начал);
///  • вероятности четвёрок букв — для слов, которых в словаре нет: имён, сленга, опечаток.
///
/// Файл отображается в память и только читается. Оценка нажатия — несколько обращений к таблицам, без выделения памяти.
public final class LanguageModel: @unchecked Sendable {

    public static let magic: UInt32 = 0x544D_424C   // «TMBL»
    public static let version: UInt32 = 3
    /// Начала слов длиннее этого в словаре не хранятся: к седьмой букве язык уже ясен.
    public static let maxPrefix = 7
    public static let absent: UInt8 = 255

    struct Tables {
        var size = 0                                   // букв в алфавите + граница слова
        var ngram: UnsafePointer<UInt8>! = nil         // [a][b][c][d] → биты × 16
        var mask = 0
        var tags: UnsafePointer<UInt32>! = nil
        var word: UnsafePointer<UInt8>! = nil          // биты × 8 или absent
        var prefix: UnsafePointer<UInt8>! = nil
    }
    private let map: UnsafeRawPointer
    private let length: Int
    private var en = Tables(), ru = Tables()

    /// Цена того, что слова нет в словаре.
    public static let unknownPenalty: Float = 5

    public private(set) var pinned = false

    public init?(url: URL) {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_size > 64,
              let p = mmap(nil, Int(st.st_size), PROT_READ, MAP_PRIVATE, fd, 0), p != MAP_FAILED else { return nil }
        map = UnsafeRawPointer(p)
        length = Int(st.st_size)
        let h = map.assumingMemoryBound(to: UInt32.self)
        guard h[0] == Self.magic, h[1] == Self.version, Int(h[2]) == length else { munmap(p, length); return nil }
        // заголовок: на язык по 6 чисел — размер алфавита, смещение четвёрок, log2 слотов, смещения трёх массивов
        func read(_ at: Int) -> Tables {
            var t = Tables()
            t.size = Int(h[at])
            t.ngram = map.advanced(by: Int(h[at + 1])).assumingMemoryBound(to: UInt8.self)
            t.mask = (1 << Int(h[at + 2])) - 1
            t.tags = map.advanced(by: Int(h[at + 3])).assumingMemoryBound(to: UInt32.self)
            t.word = map.advanced(by: Int(h[at + 4])).assumingMemoryBound(to: UInt8.self)
            t.prefix = map.advanced(by: Int(h[at + 5])).assumingMemoryBound(to: UInt8.self)
            return t
        }
        en = read(3); ru = read(9)
        madvise(p, length, MADV_WILLNEED)
        // Закрепить в оперативной памяти: при её нехватке macOS выгрузит другое, а нажатие не будет ждать диска.
        pinned = mlock(p, length) == 0
    }

    deinit { munmap(UnsafeMutableRawPointer(mutating: map), length) }

    // MARK: Алфавиты

    /// Номер буквы в алфавите языка, 0 — не буква. «ё» приравнена к «е».
    @inline(__always) public static func letter(_ c: UInt16, _ l: Lang) -> UInt8 {
        if l == .en {
            if c >= 0x61 && c <= 0x7A { return UInt8(c - 0x61 + 1) }
            if c >= 0x41 && c <= 0x5A { return UInt8(c - 0x41 + 1) }
            return 0
        }
        if c >= 0x430 && c <= 0x44F { return UInt8(c - 0x430 + 1) }
        if c >= 0x410 && c <= 0x42F { return UInt8(c - 0x410 + 1) }
        if c == 0x451 || c == 0x401 { return 6 }
        return 0
    }
    public static let apostrophe: UInt8 = 27
    public static func alphabetSize(_ l: Lang) -> Int { l == .en ? 28 : 33 }

    // MARK: Хеш

    @inline(__always) public static func hashStep(_ h: UInt64, _ letter: UInt8) -> UInt64 {
        (h ^ UInt64(letter)) &* 0x9E37_79B9_7F4A_7C15 ^ (h >> 29)
    }
    public static let hashSeed: UInt64 = 0xCBF2_9CE4_8422_2325
    @inline(__always) public static func finish(_ h: UInt64) -> UInt64 {
        var x = h
        x ^= x >> 32; x = x &* 0xD6E8_FEB8_6659_FD93; x ^= x >> 32
        return x
    }

    @inline(__always) private func slot(_ t: Tables, _ h: UInt64) -> Int {
        let f = Self.finish(h)
        let tag = UInt32(truncatingIfNeeded: f >> 32) | 1     // 0 — пустой слот
        var i = Int(truncatingIfNeeded: f) & t.mask
        while true {
            let v = t.tags[i]
            if v == tag { return i }
            if v == 0 { return -1 }
            i = (i + 1) & t.mask
        }
    }

    // MARK: Оценка

    public struct Score { public var bits: Float; public var known: Bool }

    /// Законченное слово. `letters` — номера букв из `letter(_:_:)`.
    public func word(_ letters: UnsafePointer<UInt8>, _ n: Int, _ l: Lang) -> Score {
        let t = l == .en ? en : ru
        var h = Self.hashSeed
        var a = 0, b = 0, c = 0
        var sum = 0
        let s = t.size
        for i in 0..<n {
            let d = Int(letters[i])
            h = Self.hashStep(h, letters[i])
            sum += Int(t.ngram[((a * s + b) * s + c) * s + d])
            a = b; b = c; c = d
        }
        sum += Int(t.ngram[((a * s + b) * s + c) * s])
        let chars = Float(sum) * 0.0625 + Self.unknownPenalty
        let i = slot(t, h)
        if i >= 0, t.word[i] != Self.absent {
            return Score(bits: min(Float(t.word[i]) * 0.125, chars), known: true)
        }
        return Score(bits: chars, known: false)
    }

    /// Начало слова: пользователь ещё печатает.
    public func prefix(_ letters: UnsafePointer<UInt8>, _ n: Int, _ l: Lang) -> Score {
        let t = l == .en ? en : ru
        var h = Self.hashSeed
        var a = 0, b = 0, c = 0
        var sum = 0
        let s = t.size
        for i in 0..<n {
            let d = Int(letters[i])
            h = Self.hashStep(h, letters[i])
            sum += Int(t.ngram[((a * s + b) * s + c) * s + d])
            a = b; b = c; c = d
        }
        let chars = Float(sum) * 0.0625 + Self.unknownPenalty
        guard n <= Self.maxPrefix else { return Score(bits: chars, known: false) }
        let i = slot(t, h)
        if i >= 0, t.prefix[i] != Self.absent {
            return Score(bits: min(Float(t.prefix[i]) * 0.125, chars), known: true)
        }
        return Score(bits: chars, known: false)
    }

    /// Удобная обёртка для тестов и редких вызовов.
    public func word(_ s: String, _ l: Lang) -> Score {
        let v = s.utf16.map { c -> UInt8 in c == 0x27 && l == .en ? Self.apostrophe : Self.letter(c, l) }
        if v.contains(0) || v.isEmpty { return Score(bits: 99, known: false) }
        return v.withUnsafeBufferPointer { word($0.baseAddress!, $0.count, l) }
    }
}
