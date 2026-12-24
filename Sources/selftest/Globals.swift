import Core
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

let model: LanguageModel = {
    guard let m = LanguageModel(url: root.appendingPathComponent("Resources/model.bin")) else { fatalError("нет модели") }
    return m
}()

private func installed(_ id: String, _ l: Lang) -> LayoutTable {
    guard let t = SystemLayouts.installed(id: id, lang: l) else { fatalError("нет раскладки \(id)") }
    return t
}
/// ABC + «Русская — ПК» и ABC + «Русская» (в ней другие знаки препинания).
let layouts = LayoutPair(en: installed("com.apple.keylayout.ABC", .en), ru: installed(ProcessInfo.processInfo.environment["RU"] ?? "com.apple.keylayout.RussianWin", .ru))
let layoutsMac = LayoutPair(en: layouts.en, ru: installed("com.apple.keylayout.Russian", .ru))
