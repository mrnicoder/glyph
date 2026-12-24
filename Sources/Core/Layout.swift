import Carbon
import Foundation

/// Язык раскладки. Программа знает две: латинскую и русскую.
public enum Lang: UInt8, Sendable {
    case en = 0, ru = 1
    @inline(__always) public var other: Lang { self == .en ? .ru : .en }
}

/// Одно нажатие: физическая клавиша и состояние Shift / Caps Lock. Букву определяет раскладка.
public struct Stroke: Equatable, Sendable {
    public var code: UInt8
    public var shift: Bool
    public var caps: Bool
    /// Раскладка, в которой нажатие сейчас стоит в тексте.
    public var lang: Lang
    @inline(__always) public init(code: UInt8, shift: Bool, caps: Bool, lang: Lang) {
        self.code = code; self.shift = shift; self.caps = caps; self.lang = lang
    }
}

/// Таблица «клавиша + Shift + Caps Lock → символ» для одной раскладки. Поиск — одно чтение массива.
public struct LayoutTable: Sendable {
    public private(set) var chars: [UInt16]

    public init(chars: [UInt16]) {
        precondition(chars.count == 128 * 4)
        self.chars = chars
    }

    @inline(__always) public func char(_ code: UInt8, shift: Bool, caps: Bool) -> UInt16 {
        chars[Int(code & 127) << 2 | (shift ? 1 : 0) | (caps ? 2 : 0)]
    }
    @inline(__always) public func char(_ s: Stroke) -> UInt16 { char(s.code, shift: s.shift, caps: s.caps) }

    /// Обратный поиск: какой клавишей набирается символ. Нужен для выделенного текста и для тестов.
    public func strokes(lang: Lang) -> [UInt16: Stroke] {
        var map: [UInt16: Stroke] = [:]
        func add(_ codes: [Int], _ shift: Bool) {
            for code in codes {
                let c = char(UInt8(code), shift: shift, caps: false)
                if c >= 32, map[c] == nil { map[c] = Stroke(code: UInt8(code), shift: shift, caps: false, lang: lang) }
            }
        }
        // Сначала основная часть клавиатуры, потом дубли: клавиша § и цифровой блок (65…92).
        let main = (0..<65).filter { $0 != 10 } + Array(93..<128)
        for codes in [main, [10] + Array(65..<93)] { add(codes, false); add(codes, true) }
        return map
    }
}

/// Пара раскладок пользователя.
public struct LayoutPair: Sendable {
    public var en: LayoutTable
    public var ru: LayoutTable
    public init(en: LayoutTable, ru: LayoutTable) { self.en = en; self.ru = ru }

    @inline(__always) public subscript(_ l: Lang) -> LayoutTable { l == .en ? en : ru }
    @inline(__always) public func char(_ s: Stroke, _ l: Lang) -> UInt16 {
        l == .en ? en.char(s) : ru.char(s)
    }
}

/// Чтение раскладок из системы. Вызывать только из главного потока: таково требование macOS.
public enum SystemLayouts {
    public struct Source {
        public let ref: TISInputSource
        public let id: String
        public let name: String
        public let lang: Lang
    }

    private static func string(_ s: TISInputSource, _ key: CFString) -> String? {
        guard let p = TISGetInputSourceProperty(s, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }

    private static func languages(_ s: TISInputSource) -> [String] {
        guard let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceLanguages) else { return [] }
        return (Unmanaged<CFArray>.fromOpaque(p).takeUnretainedValue() as? [String]) ?? []
    }

    /// Включённые у пользователя раскладки, которые программа понимает.
    public static func enabled() -> [Source] { sources(all: false) }

    /// `all` — вместе с теми, что не включены у пользователя.
    public static func sources(all: Bool) -> [Source] {
        let filter = [kTISPropertyInputSourceType: kTISTypeKeyboardLayout as Any,
                      kTISPropertyInputSourceIsSelectCapable: true] as CFDictionary
        let list = TISCreateInputSourceList(filter, all)?.takeRetainedValue() as? [TISInputSource] ?? []
        return list.compactMap { s in
            guard let id = string(s, kTISPropertyInputSourceID) else { return nil }
            let langs = languages(s)
            let lang: Lang
            if langs.first == "ru" { lang = .ru }
            else if langs.first == "en" { lang = .en }      // не «любая латинская»: в немецкой и французской клавиши стоят иначе
            else { return nil }
            return Source(ref: s, id: id, name: string(s, kTISPropertyLocalizedName) ?? id, lang: lang)
        }
    }

    /// Раскладка по имени, даже если она не включена у пользователя. Нужна для проверок.
    public static func installed(id: String, lang: Lang) -> LayoutTable? {
        let filter = [kTISPropertyInputSourceID: id] as CFDictionary
        let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
        return list.first.flatMap { table($0, lang: lang) }
    }

    public static func currentID() -> String? {
        guard let s = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return string(s, kTISPropertyInputSourceID)
    }

    /// Строит таблицу символов раскладки для подключённой клавиатуры.
    public static func table(_ source: TISInputSource, lang: Lang) -> LayoutTable? {
        guard let p = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var out = [UInt16](repeating: 0, count: 128 * 4)
        data.withUnsafeBytes { raw in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            let kind = UInt32(LMGetKbdType())
            for code in 0..<128 {
                for m in 0..<4 {
                    let mods = UInt32((m & 1 != 0 ? 2 : 0) | (m & 2 != 0 ? 4 : 0))
                    var dead: UInt32 = 0, n = 0
                    var buf = [UniChar](repeating: 0, count: 4)
                    let st = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), mods, kind,
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &buf)
                    guard st == noErr, n == 1, buf[0] >= 32, buf[0] != 127 else { continue }
                    var c = buf[0]
                    if lang == .ru {
                        // В раскладке «Русская — ПК» заглавная Ё на клавише слева от «1» ошибочно выдаёт латинскую Ë.
                        if c == 0x00CB { c = 0x0401 } else if c == 0x00EB { c = 0x0451 }
                    }
                    out[code << 2 | m] = c
                }
            }
        }
        return LayoutTable(chars: out)
    }
}
