import Foundation

/// Преобразования выделенного текста. Чистые функции: строка на входе, строка на выходе.
public enum TextTransform {

    /// Каких букв в тексте больше.
    public static func dominant(_ s: String) -> Lang? {
        var en = 0, ru = 0
        for c in s.utf16 {
            if LanguageModel.letter(c, .en) != 0 { en += 1 } else if LanguageModel.letter(c, .ru) != 0 { ru += 1 }
        }
        return en == 0 && ru == 0 ? nil : (en > ru ? .en : .ru)
    }

    /// «ghbdtn» ↔ «привет»: те же клавиши в другой раскладке. Буквы другого языка остаются как есть.
    public static func swapLayout(_ s: String, _ layouts: LayoutPair) -> (text: String, lang: Lang)? {
        guard let from = dominant(s) else { return nil }
        let keys = layouts[from].strokes(lang: from)
        let out = s.utf16.map { c -> UInt16 in
            guard c > 32, LanguageModel.letter(c, from.other) == 0, let k = keys[c] else { return c }
            let r = layouts.char(k, from.other)
            return r == 0 ? c : r
        }
        return (String(utf16CodeUnits: out, count: out.count), from.other)
    }

    /// «ghbвет» → «привет»: слова, где перемешаны буквы двух языков, собирает в одном. Остальной текст не трогает.
    /// nil — перемешанных слов нет.
    public static func mend(_ s: String, _ d: Detector) -> (text: String, lang: Lang)? {
        let keys: [Lang: [UInt16: Stroke]] = [.en: d.layouts[.en].strokes(lang: .en), .ru: d.layouts[.ru].strokes(lang: .ru)]
        func script(_ c: UInt16) -> Lang? { LanguageModel.letter(c, .en) != 0 ? .en : LanguageModel.letter(c, .ru) != 0 ? .ru : nil }
        let u = Array(s.utf16)
        var out: [UInt16] = [], result: Lang?, i = 0
        while i < u.count {
            if u[i] <= 32 || u[i] == 45 || u[i] == 160 { out.append(u[i]); i += 1; continue }      // пробелы и дефис разделяют
            let part = Array(u[i...].prefix { $0 > 32 && $0 != 45 && $0 != 160 }); i += part.count
            let scripts = part.map(script)
            guard scripts.contains(.en), scripts.contains(.ru) else { out += part; continue }
            // Знак вроде «;» мог быть и буквой: читаем его в раскладке соседней буквы.
            var near = scripts.lazy.compactMap { $0 }.first!, strokes: [Stroke] = []
            for (c, l) in zip(part, scripts) {
                near = l ?? near
                if let k = keys[near]![c] ?? keys[near.other]![c] { strokes.append(k) }
            }
            guard strokes.count == part.count else { out += part; continue }
            let r = strokes.withUnsafeBufferPointer { b in (en: d.read(b, as: .en, complete: true), ru: d.read(b, as: .ru, complete: true)) }
            let l: Lang = r.en.known != r.ru.known ? (r.en.known ? .en : .ru) : r.en.bits < r.ru.bits ? .en : .ru
            out += strokes.map { d.layouts.char($0, l) }
            result = l
        }
        return result.map { (String(utf16CodeUnits: out, count: out.count), $0) }
    }

    /// По кругу: строчные → ЗАГЛАВНЫЕ → С Заглавной → строчные.
    public static func cycleCase(_ s: String) -> String {
        let upper = s.uppercased(), lower = s.lowercased(), title = capitalized(lower)
        if s == lower { return upper }
        if s == upper { return title == upper ? lower : title }
        return lower
    }

    private static func capitalized(_ s: String) -> String {
        var out = "", start = true
        for c in s {
            out += start && c.isLetter ? c.uppercased() : String(c)
            start = !(c.isLetter || c.isNumber || c == "'" || c == "’" || c == "-")
        }
        return out
    }

    private static let toLatin: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo", "ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
        "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch",
        "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya"]
    private static let toCyrillic: [(String, String)] = [
        ("shch", "щ"), ("yo", "ё"), ("zh", "ж"), ("kh", "х"), ("ts", "ц"), ("ch", "ч"), ("sh", "ш"), ("yu", "ю"), ("ya", "я"), ("ye", "е"), ("iy", "ий"), ("yy", "ый"),
        ("ay", "ай"), ("ey", "ей"), ("oy", "ой"), ("uy", "уй"),
        ("a", "а"), ("b", "б"), ("c", "к"), ("d", "д"), ("e", "е"), ("f", "ф"), ("g", "г"), ("h", "х"), ("i", "и"), ("j", "й"), ("k", "к"), ("l", "л"), ("m", "м"),
        ("n", "н"), ("o", "о"), ("p", "п"), ("q", "к"), ("r", "р"), ("s", "с"), ("t", "т"), ("u", "у"), ("v", "в"), ("w", "в"), ("x", "кс"), ("y", "ы"), ("z", "з")]

    /// «Привет» ↔ «Privet».
    public static func transliterate(_ s: String) -> String? {
        guard let from = dominant(s) else { return nil }
        let chars = Array(s)
        var out = "", i = 0
        while i < chars.count {
            let c = chars[i], low = Character(c.lowercased())
            var piece: String?, used = 1
            if from == .ru { piece = toLatin[low] } else {
                for (k, v) in toCyrillic where i + k.count <= chars.count && String(chars[i..<(i + k.count)]).lowercased() == k { piece = v; used = k.count; break }
            }
            guard let p = piece else { out.append(c); i += 1; continue }
            if c.isUppercase, !p.isEmpty {
                // «Щука» → «Shchuka», но «ЩУКА» → «SHCHUKA»
                let near = i + used < chars.count ? chars[i + used] : (i > 0 ? chars[i - 1] : " ")
                out += near.isUppercase ? p.uppercased() : p.prefix(1).uppercased() + p.dropFirst()
            } else { out += p }
            i += used
        }
        return out
    }
}
