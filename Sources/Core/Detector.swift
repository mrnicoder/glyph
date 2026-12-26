import Foundation

/// Читает одни и те же нажатия в двух раскладках и сравнивает, где получилось слово.
public final class Detector {
    public let model: LanguageModel
    public var layouts: LayoutPair
    private var buf = [UInt8](repeating: 0, count: 64)

    public init(model: LanguageModel, layouts: LayoutPair) {
        self.model = model
        self.layouts = layouts
    }

    /// Затирает последнее прочитанное слово.
    public func wipe() { for i in buf.indices { buf[i] = 0 } }

    /// Как выглядит набранное в одной раскладке.
    public struct Reading {
        public var bits: Float = 0        // неожиданность: меньше — больше похоже на настоящий текст
        public var letterBits: Float = 0  // часть оценки, которая относится к буквам, без знаков
        public var letters = 0
        public var known = true           // все слова есть в словаре
        public var words = 0
        public var longest = 0            // букв в самом длинном слове
        public var digitsAfterLetters = false
        public var lettersAfterDigits = false
        /// Заглавные стоят не так, как в обычном слове: «iPhone», «ПРивет», «qWeRty».
        public var oddCapitals = false
        public var abbreviation = false   // всё чтение — одно слово заглавными
        /// Слово начинается с другого частого слова: «keyfile», «nframes». Такое составное слово не спешим исправлять.
        public var startsWithKnown = false
        /// Случайный набор букв, на слово не похож.
        var gibberish: Bool { !known && letterBits > Detector.gibberishBase * Float(max(1, words)) + Detector.gibberishPerLetter * Float(letters) }
    }

    // MARK: Знаки препинания

    private static let leading = table([
        "(": 5, "\"": 5, "«": 5, "'": 7, "-": 5, "@": 5, "#": 5, "/": 6, ".": 9, "$": 7, "~": 7, "[": 8, "{": 8, "<": 8,
        "*": 6, "_": 7, "+": 6, "№": 5, "?": 10, "!": 8, ",": 17, ";": 17, ":": 9, "`": 8, "&": 10, "=": 8, "%": 10,
        "\\": 9, "|": 10, "]": 14, "}": 14, ")": 12, "^": 10, ">": 9, "§": 14, "±": 14], other: 12)
    private static let trailing = table([
        ".": 2, ",": 2, "?": 3.5, "!": 3.5, ":": 4, ")": 4, ";": 6, "\"": 5, "»": 5, "'": 7, "…": 3, "-": 6, "/": 7,
        "]": 8, "}": 8, ">": 8, "*": 6, "%": 6, "+": 6, "=": 7, "_": 8, "`": 8, "&": 9, "$": 9, "#": 8, "@": 9,
        "\\": 9, "|": 9, "^": 10, "~": 9, "<": 9, "[": 9, "{": 8, "(": 6, "№": 9, "§": 14, "±": 14], other: 12)
    private static let inner = table([
        "-": 3, ".": 7, "_": 4, "/": 4, "@": 6, "'": 5, ":": 6, ",": 12, ";": 13, "=": 6, "&": 7, "+": 6, "*": 8,
        "?": 8, "!": 10, "(": 6, ")": 7, "\"": 10, "#": 8, "$": 9, "%": 8, "~": 9, "[": 10, "]": 11, "{": 10, "}": 11,
        "<": 10, ">": 9, "`": 12, "\\": 7, "|": 9, "^": 11, "№": 11, "§": 14, "±": 14], other: 13)

    private static func table(_ d: [Character: Float], other: Float) -> [Float] {
        var t = [Float](repeating: other, count: 256)
        for (c, v) in d { t[Int(slot(c.utf16.first!))] = v }
        return t
    }
    /// Символы вне Latin-1 сворачиваются в свободные служебные ячейки.
    @inline(__always) private static func slot(_ c: UInt16) -> UInt8 {
        if c < 256 { return UInt8(c) }
        switch c {
        case 0x2116: return 1          // №
        case 0x2026: return 2          // …
        case 0x2019: return 0x27       // ’
        default: return 3
        }
    }

    /// Цена знака в конце слова.
    func trailing(_ s: Stroke, _ l: Lang) -> Float { Self.trailing[Int(Self.slot(layouts.char(s, l)))] }

    @inline(__always) public static func isDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }

    // MARK: Чтение

    /// `complete` — слово закончено; иначе последнее слово оценивается как начало.
    public func read(_ s: UnsafeBufferPointer<Stroke>, as l: Lang, complete: Bool) -> Reading {
        var r = Reading()
        let table = layouts[l]
        var n = 0                               // букв в текущем слове
        var last: UInt8 = 0, repeats = 0
        var seen = false                        // были ли уже буквы или цифры
        var tail: Float = 0, mid: Float = 0     // цена знаков, если они окажутся в конце или в середине
        var prevDigit = false
        var capitals = 0, firstCapital = false  // заглавные в текущем слове
        var typedLetters = 0                    // букв в текущем слове вместе с повторами

        func flush(complete: Bool) {
            guard n > 0 else { return }
            let score = buf.withUnsafeBufferPointer {
                complete ? model.word($0.baseAddress!, n, l) : model.prefix($0.baseAddress!, n, l)
            }
            if !complete, !score.known, n > 3 {
                for k in 3..<n where !r.startsWithKnown {
                    let head = buf.withUnsafeBufferPointer { model.word($0.baseAddress!, k, l) }
                    if head.known && head.bits < 15 { r.startsWithKnown = true }
                }
            }
            // В аббревиатуре возможны любые сочетания букв: «RFC» не хуже и не лучше, чем «КАС».
            let caps = capitals >= 2 && capitals >= n
            let bits = caps ? min(score.bits, 4 + 5 * Float(n)) : score.bits
            r.bits += bits; r.letterBits += bits
            r.known = r.known && score.known
            r.words += 1
            r.longest = max(r.longest, typedLetters)
            r.abbreviation = caps && r.words == 1
            if capitals > (firstCapital ? 1 : 0), capitals < typedLetters { r.oddCapitals = true }
            n = 0; last = 0; repeats = 0; capitals = 0; typedLetters = 0; firstCapital = false
        }

        for i in 0..<s.count {
            let c = table.char(s[i])
            var x = LanguageModel.letter(c, l)
            if x == 0, c == 0x27, l == .en, n > 0 { x = LanguageModel.apostrophe }
            if x != 0 {
                if !seen { r.bits += tail; tail = 0; mid = 0 } else if tail > 0 || mid > 0 { r.bits += mid; tail = 0; mid = 0 }
                seen = true
                r.letters += 1
                // «нуууу», «loool»: три и более одинаковых букв подряд считаются одной
                if x == last { repeats += 1 } else { repeats = 1; last = x }
                if repeats == 3 { n -= 1 } else if repeats < 3 { if n < 40 { buf[n] = x; n += 1 } else { r.bits += 6 } }
                let upper = s[i].shift != s[i].caps
                if upper { capitals += 1; if typedLetters == 0 { firstCapital = true } }
                typedLetters += 1
                if prevDigit { r.lettersAfterDigits = true }
                prevDigit = false
            } else {
                if n > 0, buf[n - 1] == LanguageModel.apostrophe { n -= 1; r.letters -= 1; mid += 5; tail += 7 }
                flush(complete: true)
                if Self.isDigit(c) {
                    if r.letters > 0 && !prevDigit { r.digitsAfterLetters = true }
                    if !seen { r.bits += tail } else { r.bits += mid }
                    tail = 0; mid = 0
                    seen = true; prevDigit = true
                } else {
                    let k = Int(Self.slot(c))
                    if seen { tail += Self.trailing[k]; mid += Self.inner[k] } else { tail += Self.leading[k] }
                    prevDigit = false
                }
            }
        }
        if n > 0, buf[n - 1] == LanguageModel.apostrophe { n -= 1; r.letters -= 1; tail += complete ? 7 : 3 }
        if n == 0 && !complete { tail = min(tail, mid == 0 ? tail : mid) }
        flush(complete: complete)
        r.bits += tail
        return r
    }

    /// Клавиша — буква хотя бы в одной из раскладок.
    @inline(__always) public func isLetterKey(_ s: Stroke) -> Bool {
        LanguageModel.letter(layouts.en.char(s), .en) != 0 || LanguageModel.letter(layouts.ru.char(s), .ru) != 0
    }
    @inline(__always) public func isLetter(_ s: Stroke, _ l: Lang) -> Bool {
        LanguageModel.letter(layouts.char(s, l), l) != 0
    }

    // Пороги подобраны на половине текстов, вторая половина оставлена для проверки.
    static let unknownFinal: Float = 4         // слова нет в словаре
    static let unknownEarly: Float = 9         // то же, пока слово ещё печатается
    static let onlyKnown: Float = 6.5          // слово есть в словаре только в другой раскладке. При 6 портится код «type(dct)»
    static let gibberishBase: Float = 14       // дороже этого бывают только случайные буквы
    static let gibberishPerLetter: Float = 5

    // MARK: Решение

    public struct Verdict {
        /// На сколько бит чтение в другой раскладке правдоподобнее текущего.
        public var delta: Float
        /// Сколько бит нужно, чтобы исправить без сомнений.
        public var needed: Float
        /// Сколько последних нажатий оставить как есть: знак препинания, набранный уже осознанно («ghbdtn,»).
        public var keepLast: Int
        public var letters: Int
        public var longest = 0            // букв в самом длинном слове
        /// Сколько бит в `delta` дали одни знаки. В программном коде знаки ничего не доказывают.
        public var signs: Float = 0
        /// Текущее чтение — случайный набор букв.
        public var gibberish = false
        public var convert: Bool { delta >= needed }
    }

    /// Законченное слово. `extra` — дополнительная осторожность, её добавляет контекст.
    /// `whole` — начало слова известно; иначе это может быть лишь его конец.
    public func judge(_ s: UnsafeBufferPointer<Stroke>, current l: Lang, extra: Float, whole: Bool = true) -> Verdict {
        let cur = read(s, as: l, complete: true)
        var alt = read(s, as: l.other, complete: true)
        let junk = cur.gibberish
        var keep = 0

        // «ghbdtn,» → «привет,», а не «приветб»: знаки в конце могли быть набраны как знаки.
        var k = 0
        var cost: Float = 5
        while k < s.count - 1 {
            let c = layouts.char(s[s.count - 1 - k], l)
            if LanguageModel.letter(c, l) != 0 || Self.isDigit(c) { break }
            cost += Self.trailing[Int(Self.slot(c))]
            k += 1
        }
        if k > 0 && k <= 3 {
            for cut in 1...k where s.count - cut > 0 {
                var c: Float = 5
                for j in 0..<cut { c += Self.trailing[Int(Self.slot(layouts.char(s[s.count - 1 - j], l)))] }
                let short = read(UnsafeBufferPointer(rebasing: s[0..<(s.count - cut)]), as: l.other, complete: true)
                if short.letters > 0 && short.bits + c < alt.bits { alt = short; alt.bits += c; keep = cut }
            }
        }

        if alt.lettersAfterDigits, !alt.digitsAfterLetters, let v = units(s, l) { return v }

        var need: Float
        switch min(alt.letters, alt.longest * 2) {
        case 0: return Verdict(delta: -99, needed: 0, keepLast: 0, letters: 0)
        case 1: need = 12
        case 2: need = 10.5
        case 3: need = 9
        default: need = 8
        }
        if !alt.known {
            // Незнакомое слово должно хотя бы походить на слово: случайный набор букв лучше оставить как есть.
            if !alt.abbreviation, alt.gibberish { return Verdict(delta: min(0, cur.bits - alt.bits), needed: 99, keepLast: 0, letters: alt.letters, gibberish: junk) }
            need += alt.abbreviation ? 6 : Self.unknownFinal
        }
        else if !cur.known, alt.letters >= 3, alt.abbreviation || whole {
            // Нужное чтение — слово, нынешнее — нет: «сым» → «csv», «ghj» → «про».
            // Конец слова («вшую») не обязан быть словом, поэтому без начала правило не действует.
            need = Self.onlyKnown
            // «ГКД» → «URL», «ЦДФТ» → «WLAN». Русских сокращений с Ъ, Ы, Ь не бывает: «КЫФ» — точно «RSA».
            if alt.abbreviation { need = l == .ru && s.contains(where: hasSign) ? -2 : alt.letters == 3 && alt.bits < 15.5 ? 3.5 : need }
        }
        // Смесь букв и цифр — чаще артикул, код или пароль, чем слово.
        if cur.digitsAfterLetters || alt.digitsAfterLetters { need += cur.lettersAfterDigits || alt.lettersAfterDigits ? 60 : (alt.longest <= 2 ? 9 : 6) }
        else if alt.lettersAfterDigits { need += alt.known && !cur.known ? -2 : 3 }   // «10rv» → «10км»
        if alt.oddCapitals { need += alt.known ? 4 : 60 }
        let signs = max(0, cur.bits - cur.letterBits - (alt.bits - alt.letterBits))
        return Verdict(delta: cur.bits - alt.bits, needed: need + extra, keepLast: keep, letters: alt.letters, longest: alt.longest, signs: signs, gibberish: junk)
    }

    /// Ъ, Ы или Ь.
    private func hasSign(_ s: Stroke) -> Bool { (27...29).contains(LanguageModel.letter(layouts.char(s, .ru), .ru)) }

    /// Число с единицей измерения. «10rv» — это «10км», а «10k» и «2x» остаются: это тоже обычные записи.
    private func units(_ s: UnsafeBufferPointer<Stroke>, _ l: Lang) -> Verdict? {
        var n = 0
        while n < s.count, !Self.isDigit(layouts.char(s[n], l)), !isLetterKey(s[n]) { n += 1 }      // «(2nd»
        let digits = n
        while n < s.count, Self.isDigit(layouts.char(s[n], l)) { n += 1 }
        guard n > digits, n < s.count, s.count - n <= 5 else { return nil }
        func unit(_ l: Lang) -> Bool {
            var w = String(utf16CodeUnits: s[n...].map { layouts.char($0, l) }, count: s.count - n).lowercased()
            while w.count > 1, let c = w.last, ".,!?;:)".contains(c), !(l == .ru && Self.units[1].contains(w)) { w.removeLast() }
            return Self.units[Int(l.rawValue)].contains(w)
        }
        switch (unit(l), unit(l.other)) {
        case (false, true): return Verdict(delta: 20, needed: 8, keepLast: 0, letters: 2)
        case (true, true): return Verdict(delta: 0.5, needed: 12, keepLast: 0, letters: 2)     // решит следующее слово
        case (true, false): return Verdict(delta: -20, needed: 8, keepLast: 0, letters: 2)
        default: return nil
        }
    }
    private static let units: [Set<String>] = [
        ["k", "m", "b", "x", "g", "l", "h", "s", "d", "p", "n", "w", "v", "a", "f", "c", "px", "em", "rem", "pt", "kg", "km", "cm", "mm", "ml", "mg", "hr", "hrs",
         "min", "mins", "sec", "ms", "gb", "mb", "kb", "tb", "st", "nd", "rd", "th", "in", "ft", "lb", "lbs", "oz", "kw", "hz", "khz", "mhz", "ghz", "fps", "am", "pm", "usd", "eur"],
        ["км", "см", "мм", "м", "г", "кг", "мг", "т", "л", "мл", "ч", "мин", "сек", "с", "шт", "руб", "р", "тыс", "млн", "млрд", "дн", "лет", "гб", "мб", "тб", "кб",
         "вт", "квт", "в", "а", "гц", "кгц", "мгц", "ггц", "чел", "стр", "й", "я", "е", "го", "му", "х", "ый", "ая", "ое", "кв", "д"]]

    /// Слово ещё печатается: исправлять на ходу можно только при полной уверенности.
    public func judgeEarly(_ s: UnsafeBufferPointer<Stroke>, current l: Lang, extra: Float) -> Verdict {
        let alt = read(s, as: l.other, complete: false)
        guard alt.letters >= 3, alt.letters <= 24, !alt.digitsAfterLetters, !alt.lettersAfterDigits, !alt.oddCapitals else {
            return Verdict(delta: -99, needed: 0, keepLast: 0, letters: alt.letters)
        }
        let cur = read(s, as: l, complete: false)
        var need: Float
        switch alt.letters {
        case 3: need = 22
        case 4: need = 18
        case 5: need = 15
        default: need = 13
        }
        if !alt.known {
            if alt.gibberish { return Verdict(delta: 0, needed: 99, keepLast: 0, letters: alt.letters) }
            need += alt.letters <= 5 ? 12 : Self.unknownEarly
        }
        if cur.known { need += 6 }
        if cur.startsWithKnown { need += 10 }
        if alt.abbreviation { need += 8 }
        return Verdict(delta: cur.bits - alt.bits, needed: need + extra, keepLast: 0, letters: alt.letters)
    }
}
