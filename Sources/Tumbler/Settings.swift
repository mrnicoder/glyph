import AppKit
import Core
import Input

struct AppRule: Codable, Identifiable, Equatable {
    var id: String          // bundle id
    var name: String
    var mode: Mode
}

struct Snippet: Codable, Identifiable, Equatable {
    var id = UUID()
    var short = ""
    var text = ""
}

/// Всё, что программа хранит на диске. Набранного текста здесь нет: только выбор пользователя.
struct Stored: Codable, Equatable {
    var autoSwitch = true
    var twoCapitals = true
    var sound = false
    var hotKey = HotKey.option
    var extraGestures = true
    var never: [String] = []
    var snippets: [Snippet] = []
    var rules: [AppRule] = []

    init() {}
    /// Чего нет в сохранённом файле, то берётся по умолчанию: обновление программы не сбросит настройки.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ v: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? v }
        autoSwitch = get(.autoSwitch, true)
        twoCapitals = get(.twoCapitals, true)
        sound = get(.sound, false)
        hotKey = get(.hotKey, .option)
        extraGestures = get(.extraGestures, true)
        never = get(.never, [])
        snippets = get(.snippets, [])
        rules = get(.rules, [])
    }
}

final class Settings: ObservableObject {
    @Published var stored: Stored { didSet { if stored != oldValue { save(); onChange() } } }
    var onChange: () -> Void = {}
    private static let key = "settings"

    init() {
        stored = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
    }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(stored), forKey: Self.key) }

    /// Содержимое файла настроек как есть — чтобы пользователь видел, что именно хранится.
    var raw: String {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(stored)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    func eraseAll() {
        UserDefaults.standard.removeObject(forKey: Self.key)
        stored = Stored()
    }

    // MARK: Правила для программ

    /// Разумные правила с самого начала. Любое можно изменить.
    static let builtIn: [String: Mode] = {
        var m: [String: Mode] = [:]
        // Терминалы: команды набирают латиницей, поэтому русский текст там не навязываем.
        for id in ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
                   "com.mitchellh.ghostty", "co.zeit.hyper", "org.tabby", "com.panic.Prompt3"] { m[id] = .toLatinOnly }
        // Менеджеры паролей, виртуальные машины и удалённые рабочие столы: не вмешиваемся.
        for id in ["com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
                   "org.keepassxc.keepassxc", "in.sinew.Enpass-Desktop", "com.nordsec.nordpass", "com.dashlane.dashlanephonefinal",
                   "com.apple.ScreenSharing", "com.microsoft.rdc.macos", "com.teamviewer.TeamViewer", "com.philandro.anydesk", "com.parallels.desktop.console",
                   "com.vmware.fusion", "com.utmapp.UTM", "org.virtualbox.app.VirtualBoxVM", "com.moonlight-stream.Moonlight"] { m[id] = .off }
        return m
    }()

    /// Правила пользователя поверх встроенных.
    var modes: [String: Mode] { Self.builtIn.merging(stored.rules.map { ($0.id, $0.mode) }, uniquingKeysWith: { $1 }) }

    func mode(for id: String) -> Mode { stored.rules.first { $0.id == id }?.mode ?? Self.builtIn[id] ?? .full }

    func setMode(_ m: Mode, id: String, name: String) {
        if let i = stored.rules.firstIndex(where: { $0.id == id }) { stored.rules[i].mode = m } else { stored.rules.append(AppRule(id: id, name: name, mode: m)) }
    }
}

extension Mode {
    var title: String {
        switch self {
        case .full: return "Исправлять всё"
        case .toLatinOnly: return "Только русские буквы → английские"
        case .manualOnly: return "Только по клавише"
        case .off: return "Не вмешиваться"
        }
    }
}

extension HotKey {
    var title: String {
        switch self {
        case .option: return "⌥ Option"
        case .rightOption: return "Правый ⌥ Option"
        case .control: return "⌃ Control"
        case .rightCommand: return "Правый ⌘ Command"
        case .doubleShift: return "Дважды ⇧ Shift"
        case .none: return "Не использовать"
        }
    }
}
