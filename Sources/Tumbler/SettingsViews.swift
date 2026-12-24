import AppKit
import Core
import Input
import ServiceManagement
import SwiftUI

enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    @discardableResult static func set(_ on: Bool) -> Bool {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { return false }
        return isOn == on
    }
}

/// Переключатель автозапуска. Если macOS отказала, объясняет, что делать.
struct LoginToggle: View {
    @State private var isOn = LoginItem.isOn
    @State private var failed = false

    var body: some View {
        Toggle("Запускать при входе в систему", isOn: Binding(get: { isOn }, set: { on in
            failed = !LoginItem.set(on) && on
            isOn = LoginItem.isOn
        }))
        if failed {
            Text("macOS не разрешила. Добавьте «Glyph» вручную: Системные настройки → Основные → Объекты входа.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct GeneralPane: View {
    @ObservedObject var app: AppDelegate
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section {
                Toggle("Исправлять раскладку автоматически", isOn: $settings.stored.autoSwitch)
                Toggle("Исправлять две заглавные: «ПРивет» → «Привет»", isOn: $settings.stored.twoCapitals)
                Toggle("Звук при исправлении", isOn: $settings.stored.sound)
                LoginToggle()
            }
            Section {
                Picker("Клавиша исправления", selection: $settings.stored.hotKey) {
                    ForEach(HotKey.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("⌥⇧ меняет регистр выделенного, ⌥⌃ — транслит", isOn: $settings.stored.extraGestures)
            } footer: {
                Text("Короткое нажатие переводит последнее слово или выделенный текст в другую раскладку, повторное возвращает обратно. Если вы отменили автоматическое исправление, программа запомнит это слово и больше его не тронет.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                LabeledContent("Версия", value: Self.version)
                LabeledContent("macOS отключала перехват клавиш", value: timeouts)
                LabeledContent("Правок не дошло", value: "\(app.losses.edits)")
            } footer: {
                Text("С запуска программы. Пока перехват отключён, нажатия не исправляются. Правки может съедать другая программа.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }

    private static var version: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] as? String ?? "?") (\(i?["CFBundleVersion"] as? String ?? "?"))"
    }

    private var timeouts: String {
        let l = app.losses
        return "\(l.timeouts)" + (l.lastTimeout.map { ", последний раз \($0.formatted(date: .abbreviated, time: .standard))" } ?? "")
    }
}

struct AppsPane: View {
    @ObservedObject var settings: Settings

    /// Правила пользователя и встроенные — для тех программ, которые есть на этом Mac.
    private var rows: [AppRule] {
        let own = Set(settings.stored.rules.map(\.id))
        let preset = Settings.builtIn.filter { !own.contains($0.key) }.compactMap { id, mode -> AppRule? in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { AppRule(id: id, name: Self.name($0), mode: mode) }
        }
        return (settings.stored.rules + preset).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private static func name(_ url: URL) -> String { FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "") }

    var body: some View {
        Form {
            Section {
                ForEach(rows) { r in
                    HStack {
                        Self.icon(r.id).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
                        Picker(r.name, selection: Binding(get: { settings.mode(for: r.id) }, set: { settings.setMode($0, id: r.id, name: r.name) })) {
                            ForEach([Mode.full, .toLatinOnly, .manualOnly, .off], id: \.self) { Text($0.title).tag($0) }
                        }
                        if settings.stored.rules.contains(where: { $0.id == r.id }) {
                            Button { settings.stored.rules.removeAll { $0.id == r.id } } label: { Image(systemName: "arrow.uturn.backward") }
                                .buttonStyle(.borderless).help("Вернуть обычное поведение").accessibilityLabel("Вернуть обычное поведение: \(r.name)")
                        }
                    }
                }
                Menu("Добавить программу") {
                    ForEach(candidates, id: \.processIdentifier) { a in
                        Button(a.localizedName ?? "") { settings.setMode(.off, id: a.bundleIdentifier ?? "", name: a.localizedName ?? "") }
                    }
                }.fixedSize()
            } footer: {
                Text("Во всех остальных программах исправляется всё. В списке для добавления — программы, запущенные сейчас.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }

    private var candidates: [NSRunningApplication] {
        let have = Set(rows.map(\.id))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && !have.contains($0.bundleIdentifier!) }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
    }

    private static func icon(_ id: String) -> Image {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)) }
        return Image(systemName: "app.dashed")
    }
}

struct WordsPane: View {
    @ObservedObject var settings: Settings
    @State private var new = ""

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Слово", text: $new, prompt: Text("Как вы его набираете, например ghbdtn")).labelsHidden().onSubmit(add)
                    Button("Добавить", action: add).disabled(Engine.learnable(new) == nil)
                }
                ForEach(settings.stored.never, id: \.self) { w in
                    HStack {
                        Text(w).textSelection(.enabled)
                        Spacer()
                        Button { settings.stored.never.removeAll { $0 == w } } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help("Убрать").accessibilityLabel("Убрать \(w)")
                    }
                }
            } footer: {
                Text("Эти слова программа не трогает. Сюда же попадают слова, исправление которых вы отменили. Всё, что похоже на пароль, код или номер, не сохраняется никогда.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }

    private func add() {
        guard let w = Engine.learnable(new) else { return }
        if !settings.stored.never.contains(w) { settings.stored.never.insert(w, at: 0) }
        new = ""
    }
}

struct SnippetsPane: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            let problems = Abbreviations.problems(settings.stored.snippets.map { ($0.short, $0.text) })
            Section {
                ForEach($settings.stored.snippets) { $s in
                    HStack(alignment: .firstTextBaseline) {
                        TextField("Сокращение", text: $s.short, prompt: Text("Сокращение")).labelsHidden().frame(width: 120)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
                        TextField("Текст", text: $s.text, prompt: Text("Полный текст"), axis: .vertical).labelsHidden().lineLimit(1...4)
                        Button { settings.stored.snippets.removeAll { $0.id == s.id } } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help("Убрать").accessibilityLabel("Убрать \(s.short)")
                    }
                    if let i = settings.stored.snippets.firstIndex(where: { $0.id == s.id }), let p = problems[i] {
                        Label(p == .space ? "Не сработает: в сокращении не должно быть пробелов." : "Не сработает: такое же сокращение есть ниже, действует оно.", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Button("Добавить автозамену") { settings.stored.snippets.append(Snippet()) }
            } footer: {
                Text("Наберите сокращение и нажмите пробел, Tab или Enter. Раскладка при этом не важна.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}

struct PrivacyPane: View {
    @ObservedObject var settings: Settings
    @State private var showRaw = false
    @State private var confirmErase = false

    var body: some View {
        Form {
            Section {
                Fact("network.slash", "Сеть запрещена самой macOS", "Программа работает в песочнице без права на сеть. Любое соединение останавливает ядро системы.")
                Fact("memorychip", "Набранное живёт только в памяти", "До 256 последних нажатий. Они стираются при щелчке, переходе в другую программу и через 30 секунд простоя. На диск попадает только слово, исправление которого вы отменили: оно видно в «Исключениях».")
                Fact("key", "Поля паролей закрыты", "Когда пароль показан точками, macOS обычно скрывает нажатия от всех программ. То, что похоже на пароль в обычном поле, программа не исправляет и не сохраняет.")
                Fact("checkmark.seal", "Можно проверить", "Сценарий verify.sh в папке с исходным кодом показывает всё это на работающей программе.")
            }
            Section("Что хранится на диске") {
                DisclosureGroup("Показать файл настроек", isExpanded: $showRaw) {
                    ScrollView { Text(settings.raw).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 150)
                }
                Button("Стереть всё и начать заново", role: .destructive) { confirmErase = true }
                    .confirmationDialog("Стереть настройки, исключения и автозамену?", isPresented: $confirmErase) {
                        Button("Стереть", role: .destructive) { settings.eraseAll() }
                        Button("Отмена", role: .cancel) {}
                    } message: { Text("Вернуть их будет нельзя.") }
            }
        }
        .formStyle(.grouped)
    }

    private struct Fact: View {
        let symbol: String, title: String, text: String
        init(_ s: String, _ t: String, _ x: String) { symbol = s; title = t; text = x }
        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).frame(width: 20).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) { Text(title); Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}
