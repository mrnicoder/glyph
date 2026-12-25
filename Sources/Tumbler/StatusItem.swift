import AppKit
import Core
import Input

/// Значок и меню в строке меню.
final class StatusItem: NSObject, NSMenuDelegate {
    private unowned let app: AppDelegate
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var shown: Badge?
    /// Когда пользователь в последний раз перешёл в другую программу.
    private(set) var lastActivation = Date.distantPast
    private var front: NSRunningApplication?

    init(_ app: AppDelegate) {
        self.app = app
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        front = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    @objc private func activated(_ n: Notification) {
        lastActivation = Date()
        let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if a?.processIdentifier != getpid() { front = a }
    }

    func update() {
        let new = Badge(app.state, app.language)
        guard new != shown, let b = item.button else { return }
        shown = new
        b.image = Self.image(new)
        // Подсказки (toolTip) нет намеренно: под нагрузкой macOS показывает её уже после ухода курсора, и она висит на экране.
        b.setAccessibilityLabel(new.voice)
    }

    // MARK: Значок

    /// Плашка с названием раскладки. Шаблонная: macOS сама красит её под строку меню.
    private static func image(_ badge: Badge) -> NSImage {
        let size = NSSize(width: 26, height: 16)
        let img = NSImage(size: size, flipped: false) { r in
            let text = NSAttributedString(string: badge.label, attributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .bold), .foregroundColor: NSColor.black])
            let t = text.size(), at = NSPoint(x: (r.width - t.width) / 2, y: (r.height - t.height) / 2)
            NSColor.black.set()
            if badge.filled {
                NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5).fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                text.draw(at: at)
            } else {
                let p = NSBezierPath(roundedRect: r.insetBy(dx: 1.25, dy: 1.25), xRadius: 4, yRadius: 4); p.lineWidth = 1.25; p.stroke()
                text.draw(at: at)
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    // MARK: Меню

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let head = NSMenuItem(title: app.state.text, action: nil, keyEquivalent: "")
        head.isEnabled = false
        m.addItem(head)
        switch app.state {
        case .needsPermission, .rivalRunning, .needsLayouts: add(m, "Что нужно сделать…") { $0.showWelcome() }
        default: break
        }
        m.addItem(.separator())

        let auto = add(m, "Исправлять автоматически") { $0.settings.stored.autoSwitch.toggle() }
        auto.state = app.settings.stored.autoSwitch ? .on : .off

        if let f = front, let id = f.bundleIdentifier, id != Bundle.main.bundleIdentifier {
            let name = f.localizedName ?? id
            let sub = NSMenu(); sub.autoenablesItems = false
            let now = app.settings.mode(for: id)
            for mode in [Mode.full, .toLatinOnly, .manualOnly, .off] {
                add(sub, mode.title) { $0.settings.setMode(mode, id: id, name: name) }.state = mode == now ? .on : .off
            }
            let holder = NSMenuItem(title: "В программе «\(name)»", action: nil, keyEquivalent: "")
            holder.submenu = sub
            m.addItem(holder)
        }
        m.addItem(.separator())

        let sel = NSMenu(); sel.autoenablesItems = false
        let ok = app.state == .working || app.state == .autoOff || app.state == .layoutStuck
        let extra = app.settings.stored.extraGestures
        for (title, g) in [("Сменить раскладку", Gesture.convert), ("Сменить регистр" + (extra ? "   ⌥⇧" : ""), .changeCase), ("Транслит" + (extra ? "   ⌥⌃" : ""), .transliterate)] {
            add(sel, title) { $0.editSelection(g) }.isEnabled = ok
        }
        let holder = NSMenuItem(title: "Выделенный текст", action: nil, keyEquivalent: "")
        holder.submenu = sel
        m.addItem(holder)
        m.addItem(.separator())

        add(m, "Настройки…", key: ",") { $0.showSettings() }
        add(m, "Завершить Glyph", key: "q") { _ in NSApp.terminate(nil) }
    }

    @discardableResult private func add(_ m: NSMenu, _ title: String, key: String = "", _ action: @escaping (AppDelegate) -> Void) -> NSMenuItem {
        let i = ActionItem(title: title, key: key) { [unowned app] in action(app) }
        m.addItem(i)
        return i
    }

    private final class ActionItem: NSMenuItem {
        private let block: () -> Void
        init(title: String, key: String, _ block: @escaping () -> Void) {
            self.block = block
            super.init(title: title, action: #selector(run), keyEquivalent: key)
            target = self
        }
        required init(coder: NSCoder) { fatalError() }
        @objc private func run() { block() }
    }
}
