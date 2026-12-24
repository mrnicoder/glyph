import AppKit
import SwiftUI

/// Окна создаются, только когда их открывают, и освобождают память после закрытия.
final class Windows: NSObject, NSWindowDelegate {
    private unowned let app: AppDelegate
    private var settings: NSWindow?
    private var welcome: NSWindow?

    init(_ app: AppDelegate) { self.app = app }

    func showSettings() {
        if settings == nil {
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            func add<V: View>(_ title: String, _ symbol: String, _ view: V) {
                let host = NSHostingController(rootView: view.frame(width: 520, height: 430))
                host.sizingOptions = .preferredContentSize
                host.title = title
                let t = NSTabViewItem(viewController: host)
                t.label = title
                t.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
                tabs.addTabViewItem(t)
            }
            add("Основное", "switch.2", GeneralPane(app: app, settings: app.settings))
            add("Программы", "macwindow", AppsPane(settings: app.settings))
            add("Исключения", "text.badge.xmark", WordsPane(settings: app.settings))
            add("Автозамена", "text.append", SnippetsPane(settings: app.settings))
            add("Приватность", "lock", PrivacyPane(settings: app.settings))
            settings = window(tabs, [.titled, .closable, .miniaturizable])
        }
        present(settings!)
    }

    func showWelcome() {
        if welcome == nil {
            let host = NSHostingController(rootView: WelcomeView(app: app) { [weak self] in self?.welcome?.close() })
            host.sizingOptions = .preferredContentSize
            welcome = window(host, [.titled, .closable])
            welcome?.title = "Glyph"
        }
        levelWelcome()
        present(welcome!)
    }

    /// Пока доступа нет, окно приветствия не прячется за настройками: из него перетаскивают значок.
    func levelWelcome() { welcome?.level = app.trusted ? .normal : .floating }

    private func window(_ c: NSViewController, _ style: NSWindow.StyleMask) -> NSWindow {
        let w = NSWindow(contentViewController: c)
        w.styleMask = style
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        return w
    }

    private func present(_ w: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ n: Notification) {
        let w = n.object as? NSWindow
        DispatchQueue.main.async { [self] in
            if w === settings { settings = nil } else if w === welcome { welcome = nil }
        }
    }
}
