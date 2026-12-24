import Core
import Foundation

/// Поле ввода без экрана: принимает то же, что настоящее приложение, — стирания и символы.
struct Field {
    var text: [UInt16] = []
    mutating func apply(_ a: Engine.Action, _ e: Engine) {
        switch a {
        case .none: break
        case .edit(let ed):
            precondition(ed.delete <= text.count, "попытка стереть больше, чем напечатано")
            text.removeLast(ed.delete)
            for s in e.strokes[ed.insert] { text.append(e.detector.layouts.char(s)) }
        case .expand(let n, let t):
            text.removeLast(n); text.append(contentsOf: Array(t.utf16))
        }
    }
    var string: String { String(utf16CodeUnits: text, count: text.count) }
}

extension LayoutPair {
    func char(_ s: Stroke) -> UInt16 { char(s, s.lang) }
}

/// «Человек за клавиатурой»: нажимает физические клавиши, имея в виду определённый текст.
final class Typist {
    let engine: Engine
    var field = Field()
    let keys: [Lang: [UInt16: Stroke]]
    var corrections = 0

    init(model: LanguageModel, layouts: LayoutPair, start: Lang) {
        engine = Engine(detector: Detector(model: model, layouts: layouts), lang: start)
        keys = [.en: layouts.en.strokes(lang: .en), .ru: layouts.ru.strokes(lang: .ru)]
    }

    func start(_ l: Lang, caution: Float = 0) { engine.reset(caution: caution); engine.layoutChanged(to: l, byUser: false); field = Field() }

    func press(_ code: UInt8, shift: Bool) {
        let a = engine.key(code, shift: shift, caps: false)
        if a != .none { corrections += 1 }
        field.apply(a, engine)
        field.text.append(engine.char(code, shift: shift, caps: false))
    }
    func space() {
        let a = engine.boundary(.space)
        if a != .none { corrections += 1 }
        field.apply(a, engine); field.text.append(32)
    }
    func enter() {
        let a = engine.boundary(.enter)
        if a != .none { corrections += 1 }
        field.apply(a, engine); engine.reset(); field.text.append(10)
    }
    func backspace(_ n: Int = 1) { for _ in 0..<n { engine.backspace(); if !field.text.isEmpty { field.text.removeLast() } } }
    func hotkey() { field.apply(engine.manual(), engine) }

    /// Набирает текст клавишами задуманного языка. `switching` — человек сам переключает раскладку перед словом другого языка.
    /// Возвращает false, если в тексте есть символ, которого нет на клавиатуре.
    func type(_ s: String, switching: Bool, finish: Bool = true) -> Bool {
        var intent = Lang.ru
        if let c = s.utf16.first(where: { Self.script($0) != nil }) { intent = Self.script(c)! }
        let u = Array(s.utf16)
        var i = 0
        while i < u.count {
            let c = u[i]
            if c == 32 {
                space(); i += 1
                // язык следующего слова определяет его первая буква
                var j = i
                while j < u.count, u[j] != 32 { if let l = Self.script(u[j]) { intent = l; break }; j += 1 }
                continue
            }
            if let l = Self.script(c) { intent = l }
            guard let k = keys[intent]![c] else { return false }
            if switching, engine.lang != intent { engine.layoutChanged(to: intent, byUser: true) }
            press(k.code, shift: k.shift)
            i += 1
        }
        if finish { enter(); field.text.removeLast() }
        return true
    }

    static func script(_ c: UInt16) -> Lang? {
        if (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) { return .en }
        if (c >= 0x410 && c <= 0x44F) || c == 0x401 || c == 0x451 { return .ru }
        return nil
    }
}
