import Core
import Foundation

/// Смена языка сочетанием ⌘Space: посреди слова, перед словом и сразу после него.
/// Уведомление о новой раскладке приходит с опозданием, ещё через `late` клавиш.
private struct Tally {
    var count = 0, bad = 0, samples: [String] = []
    var percent: Double { 100 * Double(bad) / Double(max(1, count)) }
    mutating func add(_ want: String, _ got: String) {
        count += 1
        if want != got { bad += 1; samples.append("\(want.trimmingCharacters(in: .whitespaces))→\(got.trimmingCharacters(in: .whitespaces))") }
    }
}

/// Слова из одних букв в том порядке, в каком они стоят в файле.
private func listed(_ l: Lang, _ lengths: ClosedRange<Int>, _ n: Int) -> [String] {
    Array(dictionary(l, rank: 9, lengths).prefix(n)).map { String(utf16CodeUnits: $0, count: $0.count) }
}
/// Частые слова: первые в файле идут по алфавиту и на живую речь не похожи.
private func frequent(_ l: Lang, _ lengths: ClosedRange<Int>, _ n: Int) -> [String] {
    sample(dictionary(l, rank: 3, lengths), n).map { String(utf16CodeUnits: $0, count: $0.count) }
}
/// Слова, которых не было ни в подборе порогов, ни в двух других выборках.
private func heldOut(_ l: Lang) -> [String] {
    let all = dictionary(l, rank: 9, 2...40)
    let seen = Set(sample(all, 3000) + sample(dictionary(l, rank: 3, 2...40), 3000)).union((listed(l, 4...40, 3000) + frequent(l, 4...40, 3000)).map { Array($0.utf16) })
    return sample(all.filter { $0.count >= 4 && !seen.contains($0) }, 3000).map { String(utf16CodeUnits: $0, count: $0.count) }
}
private let before: [Lang: String] = [.en: "please open the ", .ru: "сегодня поставил "]

/// Слово начато не на том языке, после `k` букв человек жмёт ⌘Space и печатает дальше.
private func corrected(_ words: [String], _ l: Lang, after k: Int, late: Int) -> Tally {
    var r = Tally()
    let t = Typist(model: model, layouts: layouts, start: l.other)
    for w in words where w.utf16.count >= k {
        t.start(l.other)
        t.keys(before[l.other]!, l.other)
        t.keys(String(w.prefix(k)), l); t.toggle(late: late); t.keys(String(w.dropFirst(k)) + " ", l); t.arrive()
        // После сменённого посреди слова языка включён должен остаться язык слова. Сменили после последней буквы — выбор человека.
        let lang = w.utf16.count > k ? "|\(l)" : "", start = before[l.other]!
        guard t.field.string.hasPrefix(start) else { r.add(w, t.field.string); continue }
        r.add(w + " " + lang, t.field.string.dropFirst(start.count) + (lang.isEmpty ? "" : "|\(t.engine.lang)"))
    }
    return r
}
/// Человек сменил язык перед словом и набрал его верно.
private func ahead(_ words: [String], _ l: Lang, late: Int) -> Tally {
    var r = Tally()
    let t = Typist(model: model, layouts: layouts, start: l.other)
    for w in words {
        t.start(l.other)
        t.keys(before[l.other]!, l.other); t.toggle(late: late); t.keys(w + " ", l); t.arrive()
        r.add(w + " ", String(t.field.string.dropFirst(before[l.other]!.count)))
    }
    return r
}
/// Верное слово, и человек меняет язык сразу после него, ещё до пробела: следующее слово будет на другом языке.
private func behind(_ words: [String], _ l: Lang, late: Int) -> Tally {
    var r = Tally()
    let t = Typist(model: model, layouts: layouts, start: l)
    for w in words {
        t.start(l)
        t.keys(before[l]! + w, l); t.toggle(late: late); t.space(); t.keys(before[l.other]!, l.other); t.arrive()
        r.add(w + " " + before[l.other]!, String(t.field.string.dropFirst(before[l]!.count)))
    }
    return r
}

/// Верное слово, пробел, и только потом человек меняет язык: следующее слово будет на другом. Цена правила «спохватился».
private func afterSpace(_ words: [String], _ l: Lang, late: Int) -> Tally {
    var r = Tally()
    let t = Typist(model: model, layouts: layouts, start: l)
    for w in words {
        t.start(l)
        t.keys(before[l]! + w + " ", l); t.toggle(late: late); t.keys(before[l.other]!, l.other); t.arrive()
        r.add(w + " " + before[l.other]!, String(t.field.string.dropFirst(before[l]!.count)))
    }
    return r
}

/// Слово, ⌘Space, знак, пробел. `right` — слово набрано верно, язык меняют ради следующего; иначе начато не на том языке.
/// Без знака (`sign` пуст) — то же, но сразу пробел.
/// `ours` — строка начата не на том языке, и верный включил Glyph: человек об этом мог и не знать.
private func signed(_ words: [String], _ l: Lang, right: Bool, ours: Bool = false, _ sign: String, late: Int) -> Tally {
    var r = Tally()
    let start = right ? l : l.other, t = Typist(model: model, layouts: layouts, start: start), text = before[start]!
    for w in words {
        t.start(ours ? start.other : start)
        t.keys(text, start); t.keys(w, l); t.toggle(late: late); t.keys(sign + " ", start.other); t.arrive()
        r.add(w + sign + " ", String(t.field.string.dropFirst(text.count)))
    }
    return r
}
/// Все слова проверочных текстов и первые слова словаря.
private func everyday(_ l: Lang) -> [String] {
    let texts = ["chat", "english"].flatMap { tokens(root.appendingPathComponent("exam/\($0).txt").path) }.filter { $0.allSatisfy { script($0) == l } }
    let lone = l == .ru ? "яивускоа".map(String.init) : ["a", "I"]
    return texts + (lone + listed(l, 1...40, 3000)).filter { !texts.contains($0) }
}

/// Смешанные слова без знака внутри: их человек набирает, меняя язык на стыке.
private let ownMixed = ["PDFка", "APIшка", "Telegramом", "githubом", "SQLный", "GitHubа", "Figmaе", "Slackе", "IDшник", "URLы", "HTMLка", "CSSом", "JSONа", "VPNом", "PRы",
                        "Dockerом", "Excelя", "Wordе", "Zoomе", "iPhoneа", "MacBookом", "Pythonом", "Reactа", "USBшный", "CRMка", "SEOшник", "HRы", "QAшник", "DevOpsом", "Notionе", "Jiraе", "UXер"]
private func script(_ c: Character) -> Lang { Typist.script(c.utf16.first!)! }
/// Слова текста из одних букв, без повторов.
private func tokens(_ file: String) -> [String] {
    var seen = Set<String>()
    return try! String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isWhitespace).compactMap { w in
        let t = w.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
        return t.count > 1 && t.utf16.allSatisfy { Typist.script($0) != nil } && seen.insert(t).inserted ? t : nil
    }
}
private func isMixed(_ w: String) -> Bool { w.contains { script($0) == .en } && w.contains { script($0) == .ru } }
/// Имена и редкие слова: в словаре их нет, строчными от 4 букв.
private func unfamiliar(_ all: [String], _ l: Lang) -> [String] {
    all.filter { w in w.utf16.count >= 4 && w == w.lowercased() && w.allSatisfy { script($0) == l } && !model.word(w, l).known }
}
/// «cобытие» с латинской «c» — опечатка в тексте. По клавишам это ровно слово, начатое не на том языке, и исправить его правильно:
/// отличить такое от «начал не на том языке и поменял» нельзя, а оно проверено выше.
private func misprint(_ w: String) -> Bool {
    let keys = [Lang.en: layouts.en.strokes(lang: .en), .ru: layouts.ru.strokes(lang: .ru)]
    let s = w.utf16.map { keys[Typist.script($0)!]![$0]! }, d = Detector(model: model, layouts: layouts)
    return s.withUnsafeBufferPointer { p in [Lang.en, .ru].contains { let r = d.read(p, as: $0, complete: true); return r.known && !r.oddCapitals } }
}
private func mixed(_ tokens: [String], late: Int) -> Tally {
    var r = Tally()
    let t = Typist(model: model, layouts: layouts, start: .ru)
    for w in tokens {
        var l = script(w.first!)
        t.start(l); t.keys(before[l]!, l)
        // Человек смотрит на экран: если нужный язык уже включён, менять нечего.
        for c in w { if script(c) != l { l = l.other; if t.layout != l { t.toggle(late: late) } }; t.keys(String(c), l) }
        t.space(); t.arrive()
        r.add(w + " ", String(t.field.string.dropFirst(before[script(w.first!)]!.count)))
    }
    return r
}

/// Опоздание на 0, 1 и 2 клавиши считаются одновременно.
private func late(_ measure: @escaping (Int) -> Tally) -> [Tally] {
    var out = [Tally](repeating: Tally(), count: 3)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: 3) { n in let t = measure(n); lock.lock(); out[n] = t; lock.unlock() }
    return out
}

/// Замер смены языка. false — порог не пройден. `file` — текст, из которого берутся смешанные и незнакомые слова.
func toggle(show: Int, file: String? = nil) -> Bool {
    var ok = true
    func row(_ name: String, _ r: [Tally], max: Double?, half: Bool = false) {
        let worst = r.max { $0.percent < $1.percent }!
        let good = worst.count > 0 && worst.percent <= max ?? 100
        if !good { ok = false }
        print("\(max == nil ? "·" : good ? "✓" : "✗") \(name): " + r.map { String(format: "%.2f", $0.percent) }.joined(separator: " / ") + " %"
              + (max.map { String(format: " при пороге %.2f", $0) } ?? "") + " из \(worst.count)")
        if show > 0, worst.bad > 0 { print("    " + sample(worst.samples, show).joined(separator: " | ")) }
    }
    print("Испорчено слов; через дробь — уведомление опоздало на 0 / 1 / 2 клавиши")
    for l in [Lang.en, .ru] {
        let name = l == .en ? "англ." : "рус."
        for (what, list) in [("", listed(l, 4...40, 3000)), (" частые", frequent(l, 4...40, 3000)), (" отложенные", heldOut(l))] {
            for k in 1...5 { row("\(name)\(what) от 4 букв, смена после \(k)", late { corrected(list, l, after: k, late: $0) }, max: 1) }
        }
        for (what, list) in [("", listed(l, 2...3, 300)), (" частые", frequent(l, 2...3, 300))] {
            for k in 1...2 { row("\(name)\(what) из 2–3 букв, смена после \(k)", late { corrected(list, l, after: k, late: $0) }, max: 10) }
        }
        let all = listed(l, 4...40, 3000) + listed(l, 2...3, 300) + frequent(l, 2...40, 3000)
        row("\(name) смена перед словом", late { ahead(all, l, late: $0) }, max: 0)
        row("\(name) смена сразу после верного слова", late { behind(frequent(l, 2...40, 3000), l, late: $0) }, max: nil)
    }
    for l in [Lang.en, .ru] {
        let name = l == .en ? "англ." : "рус.", words = everyday(l)
        row("\(name) верное слово, пробел, ⌘Space", late { afterSpace(words + frequent(l, 1...40, 3000), l, late: $0) }, max: nil)
        for sign in [",", ".", ":"] {
            row("\(name) верное слово, ⌘Space, «\(sign)»", late { signed(words, l, right: true, sign, late: $0) }, max: 0)
            row("\(name) то же, язык включил Glyph, «\(sign)»", late { signed(words, l, right: true, ours: true, sign, late: $0) }, max: nil)
            let plain = late { signed(words, l, right: false, "", late: $0) }.map(\.percent).min()!
            row("\(name) слово не на том языке, ⌘Space, «\(sign)»; порог — то же без знака", late { signed(words, l, right: false, sign, late: $0) }, max: plain)
        }
    }
    let all = file.map(tokens) ?? [], blends = ownMixed + all.filter { isMixed($0) && !ownMixed.contains($0) }, typos = blends.filter(misprint)
    row("смешанные слова", late { n in mixed(blends.filter { !typos.contains($0) }, late: n) }, max: 0)
    if !typos.isEmpty { row("опечатки с буквой чужого языка, по клавишам — обычное слово", late { mixed(typos, late: $0) }, max: nil) }
    for l in [Lang.en, .ru] {
        let rare = sample(unfamiliar(all, l), 2000)
        if !rare.isEmpty { for k in 1...5 { row("\(l == .en ? "англ." : "рус.") нет в словаре, смена после \(k)", late { corrected(rare, l, after: k, late: $0) }, max: nil) } }
    }
    return ok
}
