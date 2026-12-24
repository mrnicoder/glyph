import Foundation

/// Что разрешено делать в текущем приложении.
public enum Mode: UInt8, Sendable, Codable, CaseIterable {
    /// Исправлять в обе стороны.
    case full
    /// Терминал: только русские буквы → английские, и никогда по Enter, чтобы не запустить непрочитанную команду.
    case toLatinOnly
    /// Только по горячей клавише.
    case manualOnly
    /// Не вмешиваться совсем.
    case off
}

/// Ведёт набранное, решает, когда и что исправить. Не знает ни об окнах, ни о системе: получает нажатия, возвращает правки.
/// Помнит только последние слова, в оперативной памяти, и стирает их при любом перемещении курсора.
public final class Engine {

    /// Правка: стереть `delete` символов и напечатать нажатия `insert` из `strokes`, каждое в своей раскладке.
    public struct Edit: Equatable {
        public var delete: Int
        public var insert: Range<Int>
        public var automatic: Bool
    }
    public enum Action: Equatable {
        case none
        case edit(Edit)
        /// Автозамена: стереть сокращение и напечатать текст.
        case expand(delete: Int, text: String)
    }
    public enum Boundary { case space, enter, tab }

    // MARK: Настройки

    public var mode: Mode = .full
    public var autoSwitch = true
    public var fixTwoCapitals = true
    /// Слова в том виде, как их набирают, которые пользователь просил не трогать.
    public var never: Set<String> = [] { didSet { if never != oldValue { neverChanged() } } }
    /// Сокращение → текст.
    public var snippets: [String: String] = [:] { didSet { indexSnippets() } }
    /// Пользователь отменил автоматическую правку слова.
    public var onRejected: ((String) -> Void)?
    /// Пользователь передумал и вернул правку: слово больше не исключение.
    public var onAccepted: ((String) -> Void)?
    private var lastRejected: String?

    // MARK: Состояние

    public private(set) var strokes: [Stroke] = []
    /// Меняется, когда набранное забыто или сдвинуто: старые номера нажатий больше не годятся.
    public private(set) var epoch = 0
    /// Раскладка, в которой сейчас печатает пользователь.
    public private(set) var lang: Lang
    public let detector: Detector

    /// Короткое слово, про которое нельзя сказать наверняка: «z», «yt», «d». Исправляется задним числом.
    private struct Doubt { var range: Range<Int>; var delta: Float; var adjacent: Bool }
    /// Последняя автоматическая правка — чтобы отменить её целиком.
    private struct Undo { var flipped: [Range<Int>]; var end: Int; var capital: Int?; var from: Lang }

    private var wordStart = 0           // начало текущего слова (после пробела)
    private var doubts: [Doubt] = []
    private var undo: Undo?
    private var locked = false          // текущее слово автоматически не трогать
    private var rejecting = false       // отмена посреди слова: запомнить его, когда допечатают
    private var disagreed = false       // человек сам вернул раскладку посреди исправленного слова
    private var flips = 0               // сколько раз текущее слово уже исправлено автоматически
    private var caution: Float = 0      // осторожность, накопленная контекстом
    private var firstCaution: Float = 0 // осторожность для самого первого слова: слева от него может стоять начало слова
    private var switchedByUs = false    // текущую раскладку включила программа, а не человек
    private var seenEn = 0, seenRu = 0  // сколько слов каждого языка подтвердилось в этой строке
    private var code = 0                // сколько ближайших слов считать программным кодом
    private var neverPrefixes: Set<String> = []
    private var anyCase: [String: String] = [:]     // автозамена: сокращение строчными → текст

    private static let capacity = 256
    private static let loneRussian: Set<UInt8> = [1, 2, 3, 7, 9, 11, 15, 18, 20, 32]   // а б в ж и к о с у я
    private static let maxLookBack = 48

    public init(detector: Detector, lang: Lang) {
        self.detector = detector
        self.lang = lang
        strokes.reserveCapacity(Self.capacity + 16)
    }

    // MARK: События извне

    /// Для `reset` после щелчка, стрелок и других перемещений курсора: «красив|ые» — набранное может быть концом слова.
    public static let midWordCaution: Float = 1
    /// Добавка для двух букв: «ые» и «st», «ds» и «вы» сами по себе неразличимы. Такое слово исправит следующее.
    private static let shortEnding: Float = 7

    /// Курсор мог оказаться где угодно: всё забыть. `caution` — насколько осторожно судить первое слово после этого:
    /// 0 — оно начинается с начала, `midWordCaution` — возможно, с середины.
    public func reset(caution c: Float = 0) {
        wipe()
        epoch += 1
        wordStart = 0
        doubts.removeAll(keepingCapacity: true)
        undo = nil
        locked = false; rejecting = false; disagreed = false; flips = 0
        seenEn = 0; seenRu = 0; code = 0
        caution = 0; firstCaution = c
    }

    /// Затирает нажатия в памяти, а не только забывает об их количестве.
    private func wipe() {
        detector.wipe()
        eraseLast(strokes.count)
    }
    private func eraseLast(_ n: Int) {
        for i in strokes.count - n..<strokes.count { strokes[i] = Stroke(code: 0, shift: false, caps: false, lang: .en) }
        strokes.removeLast(n)
    }

    /// Раскладка сменилась. Если это сделал пользователь, ближайшее слово он набирает осознанно.
    public func layoutChanged(to l: Lang, byUser: Bool) {
        guard l != lang else { return }
        lang = l
        switchedByUs = !byUser
        if byUser, flips == 1, let r = undo?.flipped.last, r.lowerBound >= wordStart, strokes[r.lowerBound].lang != l {
            // «fcn» стало «аст», и человек вернул английскую: значит, правка лишняя. Готовое слово, «Figma», остаётся.
            disagreed = !slice(r.lowerBound, strokes.count) { detector.read($0, as: l.other, complete: true) }.known
        }
        if byUser { caution = max(caution, 6); doubts.removeAll(keepingCapacity: true) }
    }

    public func backspace() {
        guard !strokes.isEmpty else {
            // Стирают незнакомый текст: слева может остаться начало слова.
            firstCaution = max(firstCaution, Self.midWordCaution)
            return
        }
        eraseLast(1)
        let n = strokes.count
        if let u = undo, n < u.end { undo = nil }
        doubts.removeAll { $0.range.upperBound > n }
        if n < wordStart {
            // Вернулись в уже принятое слово: пользователь правит его сам.
            wordStart = startOfWord(before: n)
            locked = true
        }
        if n == wordStart { locked = false; rejecting = false; flips = 0 }
    }

    // MARK: Нажатия

    /// Символ, который даст клавиша в текущей раскладке. 0 — клавиша ничего не печатает.
    @inline(__always) public func char(_ code: UInt8, shift: Bool, caps: Bool) -> UInt16 {
        detector.layouts[lang].char(code, shift: shift, caps: caps)
    }

    /// Печатная клавиша, кроме пробела. Само нажатие ещё не дошло до приложения: правка касается предыдущих,
    /// а это нажатие нужно пропустить уже в раскладке `lang`.
    public func key(_ code: UInt8, shift: Bool, caps: Bool) -> Action {
        trim()
        let s = Stroke(code: code, shift: shift, caps: caps, lang: lang)
        guard detector.isLetterKey(s) else { return sign(s) }
        strokes.append(s)
        if disagreed {
            disagreed = false
            if detector.isLetter(s, lang), let back = takeBack(pending: 1) { return back }
        }
        if flips == 1, looksSecret(), let back = takeBack(pending: 1) { return back }
        guard mayAct, flips == 0 else { return .none }
        let run = runStart(), end = strokes.count
        let from = lastSegment(run, end) ?? run
        guard end - from >= 3 else { return .none }
        let inCode: Float = from > wordStart && looksLikeCode(wordStart, from) ? Self.codeCaution : 0
        let v = slice(from, end) { detector.judgeEarly($0, current: lang, extra: extra(from) + inCode) }
        guard v.convert, !looksSecret(), allowedEarly(from, end) else { return .none }
        let start = spread(run, from)
        return convert(start..<end, lookBack: start == wordStart, pending: 1)
    }

    /// Пробел, Enter или Tab. Вызывается до того, как нажатие дошло до приложения.
    /// После Enter и Tab вызывающий обязан сделать `reset()`, как только напечатает правку.
    public func boundary(_ b: Boundary) -> Action {
        trim()
        var action = Action.none
        if strokes.count > wordStart {
            if let text = snippet(b) {
                action = .expand(delete: strokes.count - wordStart, text: text)
                reset()
                return action
            }
            if !(mode == .toLatinOnly && b == .enter) { action = finishWord(last: true) }
        }
        if b == .space { strokes.append(Stroke(code: 49, shift: false, caps: false, lang: lang)) }
        wordStart = strokes.count
        locked = false; rejecting = false; disagreed = false; flips = 0
        return action
    }

    /// Знак, который не буква ни в одной раскладке: цифра, дефис, скобка.
    private func sign(_ s: Stroke) -> Action {
        disagreed = false
        var action = Action.none
        if !Detector.isDigit(detector.layouts.char(s, lang)), strokes.count > wordStart { action = finishWord(last: false, next: s) }
        var t = s
        t.lang = lang
        strokes.append(t)
        return action
    }

    private var mayAct: Bool {
        autoSwitch && !locked && (mode == .full || (mode == .toLatinOnly && lang == .ru))
    }

    // MARK: Решение о слове

    /// `last` — после слова пробел или Enter; иначе это часть перед знаком `next`, и слово ещё продолжится.
    private func finishWord(last: Bool, next: Stroke? = nil) -> Action {
        let from = runStart(), end = strokes.count
        let e = extra(from)
        if last { caution = 0 }
        if last, rejecting { reject(text(wordStart, end)) }
        guard mayAct, flips < 2, from < end, !looksSecret() else { if last { confirm(counting: false) }; return .none }

        let inCode = looksLikeCode(wordStart, end, next: next)
        if looksLikeCode(from, end) { code = 4 } else if last, code > 0 { code -= 1 }
        var v = slice(from, end) { detector.judge($0, current: lang, extra: e) }
        if inCode { v.delta -= v.signs }
        if wordStart == 0, firstCaution > 0, v.letters == 2 { v.needed += Self.shortEnding }
        let otherSeen = lang == .en ? seenRu : seenEn
        if v.longest <= 4, code > 0 || inCode {
            v.needed += 10
        } else if v.letters <= 2, switchedByUs, otherSeen > 0, !strokes[from].shift {
            // Раскладку включили мы, а строка начиналась на другом языке: в «скачал Telegram b» последняя буква — «и».
            v.needed = min(v.needed, 8)
        }
        var word = from..<end
        if let seg = lastSegment(from, end) {
            // «html-cnhfybwf»: первая часть верна, исправить нужно только последнюю
            let w = slice(seg, end) { detector.judge($0, current: lang, extra: e + 3 + (inCode ? Self.codeCaution : 0)) }
            let start = spread(from, seg)
            if start > from {
                if w.convert { v = w; word = start..<end } else { v.delta = min(v.delta, 0) }
            }
        }
        if v.convert, allowed(word) {
            note(lang.other)
            return convert(word.lowerBound..<(end - v.keepLast), lookBack: word.lowerBound == wordStart, pending: 0)
        }
        guard last else { return .none }
        // Исправили на ходу, а дальше пошёл случайный набор букв: вернуть, как набрано.
        if flips == 1, v.gibberish, let back = takeBack(pending: 0) { return back }

        if v.delta > 0, v.letters > 0, from == wordStart {
            // Два сомнительных слова подряд уже убедительны.
            if v.letters > 1, let d = doubts.last, d.adjacent, d.delta + v.delta >= v.needed + 5, allowed(from..<end) {
                note(lang.other)
                return convert(from..<(end - v.keepLast), lookBack: true, pending: 0)
            }
            if doubts.count == 4 { doubts.removeFirst() }
            // Одиночная заглавная посреди строки («plan B») — скорее всего, так и задумана.
            let lone = v.letters == 1 && strokes[from].shift && wordStart > 0
            if !lone { doubts.append(Doubt(range: from..<(end - v.keepLast), delta: v.delta, adjacent: true)) }
        } else {
            confirm(counting: v.delta < -6)
        }
        return capitals()
    }

    /// Слово верно: сомнения перед ним остаются только там, где строка началась на другом языке.
    private func confirm(counting: Bool) {
        if counting { note(lang) }
        for i in doubts.indices { doubts[i].adjacent = false }
        doubts.removeAll { $0.range.lowerBound > 0 }
    }

    private func note(_ l: Lang) { if l == .en { seenEn += 1 } else { seenRu += 1 } }

    /// Части слова перед последней, которые тоже набраны не в той раскладке: «gj-vjtve» → «по-моему» целиком,
    /// но «html-cnhfybwf» → только «страница». Возвращает начало куска, который нужно исправить.
    private func spread(_ from: Int, _ seg: Int) -> Int {
        var start = seg
        while start > from {
            var a = start - 1
            while a > from, !detector.isLetterKey(strokes[a - 1]) { a -= 1 }       // знаки между частями
            let signs = a
            while a > from, detector.isLetterKey(strokes[a - 1]) { a -= 1 }        // сама часть
            if a == signs { return from }
            if signs - a == 1 {
                // Одна буква перед дефисом: «e-mail» и «я-то» целиком, но «x-координата» — только второе слово.
                guard lang == .ru || Self.loneRussian.contains(LanguageModel.letter(detector.layouts.char(strokes[a], .ru), .ru)) else { return start }
                start = a
                continue
            }
            if slice(a, signs, { detector.judge($0, current: lang, extra: 0) }).delta <= 0 { return start }
            start = a
        }
        return start
    }

    /// Похоже на пароль, ключ или артикул: «kT7$hj2», «aB3xQ9». Такое не исправляется и не запоминается.
    private func looksSecret() -> Bool {
        var upper = 0, lower = 0, digits = 0, digitRuns = 0, symbols = 0, ats = 0
        var mixed = false                               // цифры между буквами: «a5b»
        var lettersInRun = false, digitAfterLetter = false, prevDigit = false, firstLetter = true, laterUpper = false
        let end = strokes.count
        for i in wordStart..<end {
            let s = strokes[i]
            let c = detector.layouts.char(s, .en)
            if detector.isLetterKey(s) {
                if digitAfterLetter { mixed = true }
                if s.shift != s.caps { upper += 1; if !firstLetter { laterUpper = true } } else { lower += 1 }
                firstLetter = false; lettersInRun = true; prevDigit = false
            } else if Detector.isDigit(c) {
                digits += 1
                if !prevDigit { digitRuns += 1 }
                prevDigit = true
                if lettersInRun { digitAfterLetter = true }
            } else {
                prevDigit = false; lettersInRun = false; digitAfterLetter = false
                switch c {
                case 0x40 where i > wordStart && i + 1 < end: ats += 1                             // @ в адресе почты
                case 0x21, 0x23, 0x24, 0x25, 0x5E, 0x26, 0x2A, 0x5F, 0x2B, 0x3D:                    // ! # $ % ^ & * _ + =
                    if i > wordStart && i + 1 < end { symbols += 1 }
                default: break
                }
            }
        }
        if ats > 1 || (ats == 1 && (symbols > 0 || laterUpper)) { symbols += ats }
        let bothCases = upper > 0 && lower > 0
        return (mixed && (bothCases || digitRuns > 1 || symbols > 0)) || (symbols > 0 && (digits > 0 || (laterUpper && lower > 0)))
    }

    /// Добавка для части слова после программного знака: в «type(dct)» и «_http_vsn» язык уже ясен из начала.
    private static let codeCaution: Float = 16

    /// «self._dbg(1,», «data=b», «%d», «b''»: знаки, одинаково чуждые обычному тексту на обоих языках.
    /// `next` — знак, который сейчас нажат, но в набранное ещё не попал.
    private func looksLikeCode(_ a: Int, _ b: Int, next: Stroke? = nil) -> Bool {
        if let next, detector.layouts.char(next, .en) == 0x5F { return true }      // ns_
        for i in a..<b {
            switch detector.layouts.char(strokes[i], .en) {
            case 0x5F, 0x3D, 0x2A, 0x5C, 0x5E:                             // _ = * \ ^
                return true
            case 0x7C where i == a || !detector.isLetterKey(strokes[i - 1]):     // | и ||, но не «кг/мин»: это та же клавиша
                return true
            case 0x25 where i + 1 < b && detector.isLetterKey(strokes[i + 1]):   // %d, но не 50%
                return true
            case 0x22, 0x27:                                               // b'' и r"(: одна буква, кавычка и снова знак
                func letter(_ k: Int) -> Bool { k >= a && detector.isLetter(strokes[k], .en) }
                if letter(i - 1), !letter(i - 2), i + 1 < b ? !letter(i + 1) : next != nil { return true }
            case 0x28 where i > a && detector.isLetterKey(strokes[i - 1]):       // foo(
                return true
            default: break
            }
        }
        return false
    }

    // MARK: Правки

    /// Переводит слово в другую раскладку, при `lookBack` — вместе с сомнительными словами перед ним.
    /// `pending` — сколько последних нажатий ещё не дошли до приложения.
    private func convert(_ word: Range<Int>, lookBack: Bool, pending: Int) -> Action {
        let old = lang, target = lang.other
        var flipped: [Range<Int>] = []
        if lookBack {
            for d in doubts where strokes[d.range.lowerBound].lang == old && word.lowerBound - d.range.lowerBound <= Self.maxLookBack {
                if d.adjacent || d.delta >= 6 { flipped.append(d.range) }
            }
        }
        flipped.append(word)
        doubts.removeAll(keepingCapacity: true)
        let first = apply(flipped, target)
        lang = target
        switchedByUs = true
        flips += 1
        caution = 3
        let end = strokes.count - pending
        undo = Undo(flipped: flipped, end: strokes.count, capital: nil, from: old)
        let begin = min(first, end)
        return .edit(Edit(delete: end - begin, insert: begin..<end, automatic: true))
    }

    /// Меняет раскладку нажатий и возвращает место, с которого текст на экране изменится.
    private func apply(_ ranges: [Range<Int>], _ target: Lang) -> Int {
        var first = strokes.count
        for r in ranges {
            for i in r {
                if i < first, detector.layouts.char(strokes[i], strokes[i].lang) != detector.layouts.char(strokes[i], target) { first = i }
                strokes[i].lang = target
            }
        }
        return first
    }

    /// Возвращает как набрано: слово, исправленное на ходу, оказалось не словом.
    /// Возвращается раскладка, в которой слово набрали: нынешнюю человек мог с тех пор сменить.
    private func takeBack(pending: Int) -> Action? {
        guard mode == .full, let u = undo, u.capital == nil, let last = u.flipped.last, last.lowerBound >= wordStart else { return nil }
        let back = u.from
        let first = apply(u.flipped + [u.end..<strokes.count], back)
        lang = back
        undo = nil
        locked = true
        let end = strokes.count - pending
        let begin = min(first, end)
        return .edit(Edit(delete: end - begin, insert: begin..<end, automatic: true))
    }

    /// Горячая клавиша: перевести последнее слово в другую раскладку. Повторное нажатие возвращает обратно.
    public func manual() -> Action {
        var end = strokes.count
        while end > 0, isSpace(end - 1) { end -= 1 }
        guard end > 0 else { return .none }
        let start = startOfWord(before: end)
        doubts.removeAll(keepingCapacity: true)
        caution = 6
        switchedByUs = false

        if let u = undo, u.end >= start, let last = u.flipped.last, last.lowerBound >= start {
            undo = nil
            let midWord = end == strokes.count
            if let c = u.capital {
                // Отмена «ПРивет» → «Привет»
                strokes[c].shift = true
                reject(text(start, end))
                return .edit(Edit(delete: strokes.count - c, insert: c..<strokes.count, automatic: false))
            }
            // Отмена автоматической правки: ровно то, что было изменено, и всё, что допечатано после.
            let back = u.from
            let first = apply(u.flipped + [u.end..<strokes.count], back)
            lang = back
            if midWord { locked = true; rejecting = true } else { reject(text(start, end)) }
            return .edit(Edit(delete: strokes.count - first, insert: first..<strokes.count, automatic: false))
        }

        // Перевести хвост слова, набранный в одной раскладке: в «html-страница» — только «страница».
        let l = strokes[end - 1].lang
        var from = end
        while from > start, strokes[from - 1].lang == l { from -= 1 }
        locked = end == strokes.count
        rejecting = false
        if let w = lastRejected, w == Self.learnable(text(start, end)) { never.remove(w); lastRejected = nil; onAccepted?(w) }
        undo = nil
        let first = apply([from..<strokes.count], l.other)
        lang = l.other
        return .edit(Edit(delete: strokes.count - first, insert: first..<strokes.count, automatic: false))
    }

    /// «ПРивет» → «Привет», только если слово известно словарю.
    private func capitals() -> Action {
        let w = wordStart, end = strokes.count
        guard fixTwoCapitals, mode == .full, end - w >= 4, strokes[w].shift, strokes[w + 1].shift, !strokes[w].caps else { return .none }
        for i in w..<end {
            guard strokes[i].lang == lang, !strokes[i].caps, detector.isLetter(strokes[i], lang), i < w + 2 || !strokes[i].shift else { return .none }
        }
        let r = slice(w, end) { detector.read($0, as: lang, complete: true) }
        guard r.known, r.bits < (lang == .ru ? 20 : 16), allowed(w..<end) else { return .none }
        strokes[w + 1].shift = false
        undo = Undo(flipped: [w..<end], end: end, capital: w + 1, from: lang)
        return .edit(Edit(delete: end - w - 1, insert: (w + 1)..<end, automatic: true))
    }

    // MARK: Исключения

    /// Приводит слово к виду, в котором оно хранится. Всё, что похоже на пароль, код или номер, не хранится никогда.
    public static func learnable(_ s: String) -> String? {
        let w = s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,!?:;\"'()[]{}«»-`"))
        guard (1...24).contains(w.count), !w.contains(where: { $0.isNumber || $0.isWhitespace }) else { return nil }
        // Заглавная в середине — признак пароля или идентификатора.
        let core = s.drop { !$0.isLetter }
        let inner = core.dropFirst()
        if inner.contains(where: \.isUppercase), inner.contains(where: \.isLowercase) { return nil }
        return w
    }

    private func reject(_ typed: String) {
        rejecting = false
        guard let w = Self.learnable(typed), !never.contains(w) else { return }
        never.insert(w)
        lastRejected = w
        onRejected?(w)
    }

    private func neverChanged() {
        if let w = lastRejected, !never.contains(w) { lastRejected = nil }      // стёрли из исключений — не помнить и здесь
        neverPrefixes.removeAll()
        for w in never where w.count >= 3 { for n in 3...w.count { neverPrefixes.insert(String(w.prefix(n))) } }
    }

    private func allowed(_ r: Range<Int>) -> Bool {
        if never.isEmpty { return true }
        guard let w = Self.learnable(text(r.lowerBound, r.upperBound)) else { return true }
        return !never.contains(w)
    }
    private func allowedEarly(_ a: Int, _ b: Int) -> Bool {
        neverPrefixes.isEmpty || !neverPrefixes.contains(text(a, b).lowercased())
    }

    /// Автозамена подчиняется правилу программы. В терминале по Enter она запустила бы команду, которую никто не прочитал.
    private func snippet(_ b: Boundary) -> String? {
        if snippets.isEmpty || mode == .manualOnly || mode == .off || (mode == .toLatinOnly && b == .enter) { return nil }
        for typed in [text(wordStart, strokes.count), text(wordStart, strokes.count, as: lang.other)] {
            guard let t = snippets[typed] ?? anyCase[typed.lowercased()] else { continue }
            // Перевод строки в терминале — тот же Enter.
            return mode == .toLatinOnly && t.contains(where: \.isNewline) ? nil : t
        }
        return nil
    }

    /// Из ключей, которые отличаются только регистром, для всех прочих написаний берётся строчный.
    private func indexSnippets() {
        anyCase.removeAll()
        for k in snippets.keys.sorted() { anyCase[k.lowercased()] = snippets[k] }      // строчные по порядку последние
    }

    // MARK: Вспомогательное

    @inline(__always) private func slice<T>(_ a: Int, _ b: Int, _ body: (UnsafeBufferPointer<Stroke>) -> T) -> T {
        strokes.withUnsafeBufferPointer { body(UnsafeBufferPointer(rebasing: $0[a..<b])) }
    }
    @inline(__always) private func isSpace(_ i: Int) -> Bool { strokes[i].code == 49 }

    /// Начало последнего куска слова, набранного в текущей раскладке.
    private func runStart() -> Int {
        var i = strokes.count
        while i > wordStart, strokes[i - 1].lang == lang { i -= 1 }
        return i
    }

    /// Раскладку сменили посреди слова — это продолжение, а не новое слово: нужна осторожность.
    private func extra(_ from: Int) -> Float {
        let c = wordStart == 0 ? max(caution, firstCaution) : caution
        guard from > wordStart, detector.isLetter(strokes[from - 1], strokes[from - 1].lang) else { return c }
        return c + 8
    }

    /// Начало последней части слова после дефиса, скобки, косой черты.
    private func lastSegment(_ from: Int, _ end: Int) -> Int? {
        var i = end - 1
        while i > from {
            if !detector.isLetterKey(strokes[i]) { return i + 1 < end ? i + 1 : nil }
            i -= 1
        }
        return nil
    }

    private func startOfWord(before end: Int) -> Int {
        var i = end
        while i > 0, !isSpace(i - 1) { i -= 1 }
        return i
    }

    /// Набранное в виде текста. Используется только для сверки с исключениями и автозаменой.
    public func text(_ a: Int, _ b: Int, as l: Lang? = nil) -> String {
        String(utf16CodeUnits: strokes[a..<b].map { detector.layouts.char($0, l ?? $0.lang) }, count: b - a)
    }

    /// Держит в памяти только последние слова.
    private func trim() {
        guard strokes.count >= Self.capacity else { return }
        var cut = strokes.count - Self.capacity / 2
        while cut < strokes.count, !isSpace(cut - 1) { cut += 1 }
        locked = locked || cut == strokes.count
        for i in cut..<strokes.count { strokes[i - cut] = strokes[i] }      // на месте, чтобы не оставлять копию
        eraseLast(cut)
        epoch += 1
        firstCaution = 0
        wordStart = max(0, wordStart - cut)
        doubts.removeAll(keepingCapacity: true)
        undo = nil
    }
}
