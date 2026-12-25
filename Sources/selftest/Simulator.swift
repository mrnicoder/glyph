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
    /// Раскладка сразу после решения движка, до того как её сменит человек.
    var decided = Lang.en
    /// Правки вопреки правилу программы.
    var breaches = 0

    init(model: LanguageModel, layouts: LayoutPair, start: Lang) {
        engine = Engine(detector: Detector(model: model, layouts: layouts), lang: start)
        keys = [.en: layouts.en.strokes(lang: .en), .ru: layouts.ru.strokes(lang: .ru)]
    }

    func start(_ l: Lang, caution: Float = 0) { engine.reset(caution: caution); engine.layoutChanged(to: l, byUser: false); field = Field(); waiting = nil }

    func press(_ code: UInt8, shift: Bool) {
        let a = engine.key(code, shift: shift, caps: false)
        if a != .none { corrections += 1 }
        decided = engine.lang
        obey(a); field.apply(a, engine)
        field.text.append(engine.char(code, shift: shift, caps: false))
        tick()
    }
    func space() {
        let a = engine.boundary(.space)
        if a != .none { corrections += 1 }
        decided = engine.lang
        obey(a); field.apply(a, engine); field.text.append(32)
        tick()
    }
    func enter() {
        let a = engine.boundary(.enter)
        if a != .none { corrections += 1 }
        decided = engine.lang
        obey(a); field.apply(a, engine); engine.reset(); field.text.append(10)
    }
    func backspace(_ n: Int = 1) { for _ in 0..<n { engine.backspace(); if !field.text.isEmpty { field.text.removeLast() } } }
    /// Человек жмёт ⌘Space. Движок узнаёт о нажатии сразу, а о новой раскладке — ещё через `late` клавиш.
    func toggle(late: Int = 0) {
        let next = layout.other
        arrive()
        engine.willSwitch()
        waiting = (late, next)
        if late == 0 { arrive() }
    }
    /// Пришло уведомление о новой раскладке.
    func arrive() {
        guard let w = waiting else { return }
        waiting = nil
        let a = engine.layoutChanged(to: w.to, byUser: true)
        obey(a); field.apply(a, engine)
    }
    /// Где правки запрещены, их нет, а в терминале от них не прибавляется русских букв.
    private func obey(_ a: Engine.Action) {
        guard case .edit(let e) = a, engine.mode != .full else { return }
        func russian(_ u: some Sequence<UInt16>) -> Int { u.reduce(0) { $0 + (Self.script($1) == .ru ? 1 : 0) } }
        if engine.mode != .toLatinOnly || russian(engine.strokes[e.insert].map { engine.detector.layouts.char($0) }) > russian(field.text.suffix(e.delete)) { breaches += 1 }
    }
    /// Язык, на который человек уже переключился, даже если уведомления ещё не было.
    var layout: Lang { waiting?.to ?? engine.lang }
    private var waiting: (left: Int, to: Lang)?
    private func tick() {
        guard let w = waiting else { return }
        if w.left <= 1 { arrive() } else { waiting!.left -= 1 }
    }
    /// Нажимает клавиши, которыми этот текст набирают в раскладке `l`, какая бы ни была включена.
    func keys(_ s: String, _ l: Lang) { for c in s.utf16 { if c == 32 { space() } else { let k = keys[l]![c]!; press(k.code, shift: k.shift) } } }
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
            if switching, engine.lang != intent { toggle() }
            press(k.code, shift: k.shift)
            i += 1
        }
        if finish { enter(); field.text.removeLast() }
        return true
    }

    /// Забывчивый человек: на каждом переходе между языками жмёт ⌘Space только после `k` клавиш, считая пробелы.
    /// Он помнит лишь то, что включил сам, поэтому жмёт и тогда, когда Glyph уже включил верный язык.
    /// `between` — набранное до нажатия, если оно пришлось между словами: «b ⌘Space потом» по клавишам не отличить от «plan b ⌘Space потом».
    var between: [Range<Int>] = []
    func slip(_ s: String, after k: Int, late: Int) -> Bool {
        let u = Array(s.utf16)
        guard var intent = u.lazy.compactMap(Self.script).first else { return false }
        var believed = engine.lang, typed = 0
        between = []
        for i in u.indices {
            if i == 0 || u[i - 1] == 32 { intent = u[i...].prefix { $0 != 32 }.lazy.compactMap(Self.script).first ?? intent }
            if let l = Self.script(u[i]) { intent = l }
            if intent == believed { typed = 0 } else if typed == k { if u[i - 1] == 32 { between.append(i - k..<i) }; toggle(late: late); believed = intent; typed = 0 }
            if u[i] == 32 { space() } else {
                guard let key = keys[intent]![u[i]] else { return false }
                press(key.code, shift: key.shift)
            }
            if intent != believed { typed += 1 }
        }
        arrive()
        enter(); field.text.removeLast()
        return true
    }

    static func script(_ c: UInt16) -> Lang? {
        if (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) { return .en }
        if (c >= 0x410 && c <= 0x44F) || c == 0x401 || c == 0x451 { return .ru }
        return nil
    }
}
