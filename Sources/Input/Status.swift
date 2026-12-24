import Core
import Foundation

/// Что сейчас с программой.
public enum AppState: Equatable {
    case working
    case autoOff            // исправляет только по клавише
    case needsPermission
    case rivalRunning       // открыт Punto Switcher
    case needsLayouts       // нет русской или английской раскладки
    case foreignLayout      // включена, например, немецкая или китайская
    case secureInput(by: String?)   // macOS прячет нажатия: открыто поле пароля
    case layoutStuck        // macOS не переключила раскладку по нашей просьбе
    case broken             // файл модели повреждён

    /// Всё, что нужно для работы, есть: перехват включён.
    public var isReady: Bool {
        switch self {
        case .working, .autoOff, .foreignLayout, .secureInput, .layoutStuck: return true
        case .needsPermission, .rivalRunning, .needsLayouts, .broken: return false
        }
    }

    /// Поле пароля на пару секунд — обычное дело, о нём не сообщаем.
    static let securePatience = 3.0

    public init(_ f: Facts) {
        if !f.hasModel { self = .broken }
        else if f.rival { self = .rivalRunning }
        else if !f.hasLayouts { self = .needsLayouts }
        else if !f.trusted { self = .needsPermission }
        else if let s = f.secureSeconds, s >= Self.securePatience { self = .secureInput(by: f.secureApp) }
        else if f.language == nil { self = .foreignLayout }
        else if f.layoutStuck { self = .layoutStuck }
        else { self = f.autoSwitch ? .working : .autoOff }
    }

    public var text: String {
        switch self {
        case .working: return "Исправляет раскладку сам"
        case .autoOff: return "Исправляет только по клавише"
        case .needsPermission: return "Нужно разрешение macOS"
        case .rivalRunning: return "Ждёт, пока закроется Punto Switcher"
        case .needsLayouts: return "Нужны русская и английская раскладки"
        case .foreignLayout: return "Отдыхает: включена другая раскладка"
        case .secureInput(let app): return "Отдыхает: включена защита ввода (поле пароля)" + (app.map { ", программа «\($0)»" } ?? "")
        case .layoutStuck: return "macOS не переключила раскладку, переключите её сами"
        case .broken: return "Повреждён файл словаря, соберите программу заново"
        }
    }
}

/// Всё, из чего складывается состояние.
public struct Facts {
    public var hasModel: Bool, rival: Bool, hasLayouts: Bool, trusted: Bool
    /// nil — включена посторонняя раскладка.
    public var language: Lang?
    public var autoSwitch: Bool, layoutStuck: Bool
    /// Сколько секунд подряд включена защита ввода и кто её включил, если macOS это сообщает.
    public var secureSeconds: Double?, secureApp: String?

    public init(hasModel: Bool, rival: Bool, hasLayouts: Bool, trusted: Bool, language: Lang?, autoSwitch: Bool, layoutStuck: Bool, secureSeconds: Double?, secureApp: String?) {
        self.hasModel = hasModel; self.rival = rival; self.hasLayouts = hasLayouts; self.trusted = trusted
        self.language = language; self.autoSwitch = autoSwitch; self.layoutStuck = layoutStuck
        self.secureSeconds = secureSeconds; self.secureApp = secureApp
    }
}

/// Значок в строке меню вместе с подсказкой и описанием для VoiceOver.
public struct Badge: Equatable {
    public let label: String, filled: Bool, hint: String, voice: String

    public init(_ s: AppState, _ l: Lang?) {
        switch s {
        case .working, .autoOff, .secureInput: label = l == .ru ? "РУ" : l == .en ? "EN" : "—"
        case .foreignLayout: label = "—"
        default: label = "!"
        }
        filled = s == .working
        let text = s.text.prefix(1).lowercased() + s.text.dropFirst()
        let language = l == .ru ? "русская" : l == .en ? "английская" : "другая"
        hint = "Glyph: \(text)"
        voice = "Glyph, раскладка \(language), \(text)"
    }
}

/// Сокращения для автозамены: какие сработают, а какие нет и почему.
public enum Abbreviations {
    public enum Problem { case space, repeated }
    public typealias Row = (short: String, text: String)

    private static func key(_ r: Row) -> String { r.short.trimmingCharacters(in: .whitespaces) }

    /// Из одинаковых сокращений работает последнее.
    public static func problems(_ rows: [Row]) -> [Problem?] {
        var later = Set<String>()
        return rows.reversed().map { r -> Problem? in
            let k = key(r)
            if k.contains(where: \.isWhitespace) { return .space }
            if k.isEmpty || r.text.isEmpty { return nil }
            return later.insert(k).inserted ? nil : .repeated
        }.reversed()
    }

    public static func table(_ rows: [Row]) -> [String: String] {
        var out: [String: String] = [:]
        for (r, p) in zip(rows, problems(rows)) where p == nil && !key(r).isEmpty && !r.text.isEmpty { out[key(r)] = r.text }
        return out
    }
}
