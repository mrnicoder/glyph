import Carbon
import Core
import Foundation

/// Раскладки пользователя: какая включена, как переключить. Работает только в главном потоке — таково требование macOS.
public final class LayoutSwitcher: NSObject {
    public private(set) var en: SystemLayouts.Source?
    public private(set) var ru: SystemLayouts.Source?
    /// Включённая сейчас раскладка, nil — посторонняя: её программа не понимает и не вмешивается.
    public private(set) var current: Lang?

    /// Раскладка сменилась не по нашей просьбе.
    public var onChange: () -> Void = {}
    /// Пользователь добавил или убрал раскладки.
    public var onReload: () -> Void = {}
    private var lastID: String?
    private lazy var requests = LayoutRequests(.init(current: SystemLayouts.currentID, select: { [unowned self] id in
        guard let s = [en, ru].compactMap({ $0 }).first(where: { $0.id == id }) else { return false }
        return TISSelectInputSource(s.ref) == noErr
    }))

    public override init() {
        super.init()
        reload()
        requests.onSettled = { [weak self] in self?.selectionChanged() }
        let c = DistributedNotificationCenter.default()
        c.addObserver(self, selector: #selector(selectionChanged), name: .init(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, suspensionBehavior: .deliverImmediately)
        c.addObserver(self, selector: #selector(listChanged), name: .init(kTISNotifyEnabledKeyboardInputSourcesChanged as String), object: nil, suspensionBehavior: .deliverImmediately)
    }

    public var pair: LayoutPair? {
        guard let en, let ru, let e = SystemLayouts.table(en.ref, lang: .en), let r = SystemLayouts.table(ru.ref, lang: .ru) else { return nil }
        return LayoutPair(en: e, ru: r)
    }

    private func reload() {
        let all = SystemLayouts.enabled()
        lastID = SystemLayouts.currentID()
        let now = all.first { $0.id == lastID }
        en = now?.lang == .en ? now : all.first { $0.id == en?.id } ?? all.first { $0.lang == .en }
        ru = now?.lang == .ru ? now : all.first { $0.id == ru?.id } ?? all.first { $0.lang == .ru }
        current = now?.lang
    }

    @objc private func listChanged() { reload(); onReload() }

    @objc private func selectionChanged() {
        let id = SystemLayouts.currentID()
        guard id != lastID, !requests.explains(id) else { return }      // это мы и переключили
        let before = (en?.id, ru?.id)
        reload()
        if before != (en?.id, ru?.id) { onReload() }
        onChange()
    }

    /// Занимает около 20 мс, поэтому не вызывается из потока клавиатуры.
    /// `done(false)` — macOS раскладку не включила, и в `current` записана настоящая. Если раскладку тем временем попросили
    /// сменить ещё раз или её сменил человек, `done` не вызывается: ответ уже никому не нужен.
    public func select(_ l: Lang, done: @escaping (Bool) -> Void = { _ in }) {
        guard let s = l == .en ? en : ru else { done(false); return }
        requests.request(s.id) { [weak self] ok in
            if ok { self?.lastID = s.id; self?.current = l } else { self?.reload() }
            done(ok)
        }
    }
}
