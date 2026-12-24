import AppKit
import SwiftUI

/// Три шага до начала работы. Галочки ставятся сами, как только шаг выполнен.
struct WelcomeView: View {
    @ObservedObject var app: AppDelegate
    let close: () -> Void

    @State private var sample = ""
    @State private var worked = false
    @FocusState private var typing: Bool

    private var ready: Bool { app.state.isReady }
    /// Перехват включён, но исправлять сейчас нечего или нечем.
    private var resting: Bool {
        switch app.state { case .secureInput, .layoutStuck: return true; default: return false }
    }
    private var title: String { ready && app.blocked ? "Правки не доходят" : app.state == .layoutStuck ? "Раскладка не переключается" : resting ? "Glyph отдыхает" : ready ? "Glyph работает" : app.interrupted ? "Glyph остановился" : "Осталось немного" }
    private var subtitle: String {
        if app.state == .broken { return "Повреждён файл словаря. Установите программу заново." }
        if ready, app.blocked { return "Другая программа перехватывает клавиши. Закройте недавно запущенные помощники ввода и проверьте здесь." }
        if resting { return app.state.text + "." }
        if ready { return "Проверьте прямо здесь, а потом пользуйтесь в любой программе." }
        return app.interrupted ? "Раскладка сейчас не исправляется. Чего не хватает, видно ниже." : "Галочки появятся сами, перезапускать ничего не нужно."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title2.weight(.semibold))
                    Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                Step(done: !app.rival, title: "Закройте Punto Switcher",
                     text: "Две такие программы исправляли бы друг друга. Уберите Punto и из автозапуска: Системные настройки → Основные → Объекты входа.")
                Step(done: app.trusted, title: "Разрешите исправлять текст",
                     text: "Откройте настройки, перетащите значок в список (или добавьте кнопкой «+») и включите." + (AppDelegate.partialAccessExists ? " Доступ нужен полный, а не к отдельным программам." : "")) {
                    HStack(spacing: 12) {
                        Button("Открыть настройки") { app.openAccessSettings() }
                        appIcon
                            .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) } preview: { appIcon }
                            .accessibilityElement()
                            .accessibilityLabel("Программа Glyph, значок для перетаскивания в список настроек")
                    }
                    if app.settingsFailed {
                        Text("macOS не открыла настройки. Откройте их сами: Системные настройки → Конфиденциальность и безопасность → \(AppDelegate.accessSection).")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Glyph в списке есть, а галочки здесь нет? Удалите его кнопкой «−» и добавьте снова.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !app.hasLayouts {
                    Step(done: false, title: "Добавьте русскую и английскую раскладки", text: "Системные настройки → Клавиатура → Источники ввода → Изменить.")
                }
            }
            if ready {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Проверка", text: $sample, prompt: Text("Наберите ghbdtn и нажмите пробел"))
                        .labelsHidden().textFieldStyle(.roundedBorder).autocorrectionDisabled().focused($typing)
                        .onAppear { typing = true }
                        .onChange(of: sample) { _, s in if s.lowercased().hasPrefix("привет") { worked = true } }
                    // Зелёный только у значка: зелёный текст на светлом фоне плохо читается.
                    Label { Text(worked ? "Исправление работает" : "Здесь должно получиться «привет»").foregroundStyle(worked ? .primary : .secondary) }
                        icon: { Image(systemName: worked ? "checkmark.circle.fill" : "keyboard").foregroundStyle(worked ? Color.green : .secondary) }
                }
                LoginToggle()
            }
            HStack { Spacer(); Button(ready ? "Готово" : "Позже", action: close).keyboardShortcut(.defaultAction) }
        }
        .padding(24)
        .frame(width: 480)
    }

    private var appIcon: some View {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
    }

    private struct Step<Extra: View>: View {
        let done: Bool, title: String, text: String
        @ViewBuilder var extra: () -> Extra
        init(done: Bool, title: String, text: String, @ViewBuilder extra: @escaping () -> Extra = { EmptyView() }) {
            self.done = done; self.title = title; self.text = text; self.extra = extra
        }
        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? Color.green : .secondary)
                    .accessibilityLabel(done ? "Сделано" : "Не сделано")
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).fontWeight(.medium)
                    if !done {
                        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        extra()
                    }
                }
            }
        }
    }
}
