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
    /// `chosen` — язык сменили прямо перед ним: он набран на этом языке нарочно.
    private struct Doubt { var range: Range<Int>; var delta: Float; var adjacent: Bool; var chosen: Bool }
    /// Последняя автоматическая правка — чтобы отменить её целиком.
    private struct Undo { var flipped: [Range<Int>]; var end: Int; var capital: Int?; var from: Lang; var ours: Bool }

    /// Человек сменил язык посреди слова: нажатия `start..<at` сделаны в `from`, следующие — в `to`.
    /// `fixed` — до этого слово уже исправил Glyph, `ours` — прежний язык включил он, и человек мог этого не заметить, `shown` — его чтение на экране уже выбрано,
    /// `earlier` — сомнительные слова перед ним: окажется, что начало слова набрано не в той раскладке, — значит, и они тоже.
    private struct Turn { var start: Int; var at: Int; var from: Lang; var to: Lang; var fixed: Bool; var ours: Bool; var earlier: [Doubt]; var shown = false }
    /// Состояние до смены языка. Из набранного здесь только раскладки нажатий с номера `start`, самих клавиш нет.
    private struct Before {
        var lang: Lang, caution: Float, doubts: [Doubt], undo: Undo?, turn: Turn?, turned: Bool, locked: Bool, flips: Int, ours: Bool, late: Bool
        var start: Int, langs: [Lang]
    }

    /// Короткие слова перед сменой языка переведены по частотам. `next` — начало следующего слова: оно может это опровергнуть.
    private struct Guess { var flipped: [Range<Int>]; var next: Int }

    private var wordStart = 0           // начало текущего слова (после пробела)
    private var doubts: [Doubt] = []
    private var undo: Undo?
    private var locked = false          // текущее слово автоматически не трогать
    private var rejecting = false       // отмена посреди слова: запомнить его, когда допечатают
    private var mark: Int?              // сколько было набрано, когда человек нажал смену языка
    private var awaiting = false        // уведомления о новой раскладке после этого ещё не было
    private var turn: Turn?             // язык сменили посреди текущего слова
    private var turned = false          // в текущем слове человек уже менял язык
    private var decided: Int?           // начало прошлого слова, если человек уже решил, каким ему быть
    private var before: Before?         // что было до последней смены языка, пока после неё ничего не нажато
    private var guess: Guess?           // короткое слово, исправленное потому, что сразу после него сменили язык
    private var flips = 0               // сколько раз текущее слово уже исправлено автоматически
    private var caution: Float = 0      // осторожность, накопленная контекстом
    private var firstCaution: Float = 0 // осторожность для самого первого слова: слева от него может стоять начало слова
    private var blind = false           // начало первого слова неизвестно: само оно не меняется, сколько бы раз к нему ни вернулись
    private var ours = false            // раскладку включила правка Glyph в этой строке, а человек её не менял: он мог и не заметить
    private var late = false            // в этой строке человек уже спохватывался поздно: значит, за раскладкой не следит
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
    /// Обычный порог для известного слова из одной буквы. Выше он у незнакомых слов и у букв с цифрами: им поблажки нет.
    private static let shortWord: Float = 12
    /// Перевес для слова до двух букв при наборе вслепую, когда языков в строке поровну. «of» против «ща» — 5,1.
    private static let link: Float = 5
    /// Добавка за каждое удвоение перевеса слов на нынешнем языке: «docker к» и «the settings и» исправляются, «script capital letter b» — нет.
    private static let oneSided: Float = 2.8
    /// Перевес для короткого слова, сразу после которого человек сменил язык: «docker b⌘» — «и», «vs» против «мы» — 3,4.
    private static let regret: Float = 3
    /// Перед союзом предлогов и союзов не бывает: в «usb c и» первое слово — не «с».
    private static let conjunctions: Set<String> = ["и", "а", "но", "или"]

    /// Курсор мог оказаться где угодно: всё забыть. `caution` — насколько осторожно судить первое слово после этого:
    /// 0 — оно начинается с начала, `midWordCaution` — возможно, с середины.
    /// `blind` — часть нажатий скрыла защита ввода: первое слово до пробела не трогать вовсе, иначе исправится только его видимый конец. ⌥ действует и на него.
    public func reset(caution c: Float = 0, blind b: Bool = false) {
        wipe()
        epoch += 1
        wordStart = 0
        doubts.removeAll(keepingCapacity: true)
        undo = nil
        locked = false; rejecting = false; flips = 0
        mark = nil; turn = nil; turned = false; decided = nil; before = nil; guess = nil; ours = false; late = false
        seenEn = 0; seenRu = 0; code = 0
        caution = 0; firstCaution = c; blind = b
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

    /// Нажато сочетание, которым меняют язык. Сменится ли он, ещё неизвестно: macOS сообщит позже.
    public func willSwitch() { mark = strokes.count; awaiting = true }
    /// Смены языка после `willSwitch` не последовало.
    public func didNotSwitch() { mark = nil; awaiting = false }

    /// Раскладка сменилась. Если это сделал человек, всё набранное после `willSwitch` он набирал уже на новом языке,
    /// а слово, посреди которого он нажал, читается заново.
    @discardableResult public func layoutChanged(to l: Lang, byUser: Bool) -> Action {
        let pressed = awaiting
        awaiting = false
        guard l != lang else {
            if byUser, pressed { ours = false }                 // человек выбрал язык, который Glyph успел включить раньше
            return .none
        }
        guard byUser else {
            lang = l; ours = false
            mark = nil; before = nil
            return .none
        }
        guess = nil
        if let b = before, b.lang == l { return restore(b) }
        let end = strokes.count, at = mark ?? end, old = lang, byGlyph = ours
        var start = wordStart, stop = end                       // слово, в котором или сразу после которого нажали
        if at < start {
            start = startOfWord(before: at); stop = at
            while !isSpace(stop) { stop += 1 }
        }
        let earlier = doubtful(before: start), base = earlier.first?.range.lowerBound ?? start
        before = Before(lang: lang, caution: caution, doubts: doubts, undo: undo, turn: turn, turned: turned, locked: locked, flips: flips,
                        ours: ours, late: late, start: base, langs: strokes[base...].map(\.lang))
        let shown = before!.langs, (fixed, word) = lastWord(before: at)
        lang = l; ours = false
        doubts.removeAll(keepingCapacity: true)
        if may(l) { _ = apply([at..<end], l) }
        if at == start {
            // Язык сменили перед словом: его набирают осознанно. После верной правки Glyph это не довод: нажать могли по привычке.
            if !word { caution = max(caution, 6) }
            late = regret(earlier, before: at)
        } else if stop < end {
            // Слово кончилось раньше, чем пришло уведомление.
            if !word { caution = max(caution, 6) }
            if decided != start, let t = turnedWord(start, at, from: old, fixed: fixed, ours: byGlyph, earlier) { weigh(t, stop, final: true) }
        } else if turned {
            // Второй раз в том же слове — приказ.
            locked = true; turn = nil; undo = nil
        } else {
            turned = true
            if !locked { turn = turnedWord(start, at, from: old, fixed: fixed, ours: byGlyph, earlier) }
            if turn == nil { caution = max(caution, 6) }
        }
        return redraw(base, shown, pending: 0)
    }

    /// Язык сменили сразу после короткого слова: «docker b⌘ потом». Скорее всего, человек спохватился, и решают частоты.
    /// «a», «I», «of» на своём языке чаще, чем их двойники, поэтому сомнительными не бывают и остаются.
    private func regret(_ earlier: [Doubt], before at: Int) -> Bool {
        var end = at
        while end > 0, isSpace(end - 1) { end -= 1 }
        guard let d = earlier.last, d.adjacent, !d.chosen, d.range.lowerBound == startOfWord(before: end), d.delta >= Self.regret, code == 0, may(lang),
              d.range.upperBound == end, strokes[d.range].allSatisfy(detector.isLetterKey),
              slice(d.range.lowerBound, d.range.upperBound, { detector.read($0, as: lang, complete: true) }).known,
              !measured(d.range), !(strokes[at...].firstIndex { $0.code == 49 }.map { conjunction(at, $0) } ?? false), !earlier.contains(where: { refused($0.range.lowerBound, $0.range.upperBound, lang) }) else { return false }
        let ranges = earlier.map(\.range)
        _ = apply(ranges, lang)
        undo = Undo(flipped: ranges, end: at, capital: nil, from: lang.other, ours: false)
        guess = Guess(flipped: ranges, next: at)
        return true
    }

    /// Единица после числа: «3 шт», «10 kb». Одна буква единицей не считается: «в 2024 и».
    private func measured(_ r: Range<Int>) -> Bool {
        r.count > 1 && r.lowerBound > 1 && isSpace(r.lowerBound - 1) && Detector.isDigit(detector.layouts.char(strokes[r.lowerBound - 2], .en))
    }

    private func conjunction(_ a: Int, _ b: Int) -> Bool { lang == .ru && Self.conjunctions.contains(text(a, b).lowercased()) }

    /// Следующее слово — союз: догадка о слове перед ним неверна.
    private func withdraw() -> Action {
        guard let g = guess, g.next == wordStart, conjunction(wordStart, strokes.count) else { return .none }
        let start = g.flipped[0].lowerBound, shown = strokes[start...].map(\.lang)
        _ = apply(g.flipped, lang.other)
        undo = nil; late = false
        return redraw(start, shown, pending: 0)
    }

    /// Язык вернули, ничего не нажав: первой смены как не было.
    private func restore(_ b: Before) -> Action {
        let shown = strokes[b.start...].map(\.lang)
        lang = b.lang; caution = b.caution; doubts = b.doubts; undo = b.undo; turn = b.turn; turned = b.turned
        locked = b.locked; flips = b.flips; ours = b.ours; late = b.late
        before = nil
        if may(lang) { for i in b.langs.indices { strokes[b.start + i].lang = b.langs[i] } }
        return redraw(b.start, shown, pending: 0)
    }

    public func backspace() {
        before = nil
        guard !strokes.isEmpty else {
            // Стирают незнакомый текст: слева может остаться начало слова.
            firstCaution = max(firstCaution, Self.midWordCaution)
            return
        }
        eraseLast(1)
        let n = strokes.count
        if let u = undo, n < u.end { undo = nil }
        doubts.removeAll { $0.range.upperBound > n }
        if let m = mark, n < m { mark = nil }
        if let g = guess, n < g.next { guess = nil }
        if let t = turn, n < t.at { if n > t.start { turn!.at = n } else { turn = nil } }
        if n < wordStart {
            // Вернулись в уже принятое слово: пользователь правит его сам.
            wordStart = startOfWord(before: n)
            locked = true; turn = nil
        }
        if n == wordStart { locked = false; rejecting = false; turned = false; turn = nil; flips = 0 }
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
        if before != nil { before = nil }
        let s = Stroke(code: code, shift: shift, caps: caps, lang: lang)
        guard detector.isLetterKey(s) else { return sign(s) }
        strokes.append(s)
        if let t = turn { return t.shown ? .none : reread(t, final: false, pending: 1) }
        if wordOver { return .none }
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
        if before != nil { before = nil }
        var action = Action.none
        if strokes.count > wordStart {
            if !isBlind(wordStart), let text = snippet(b) {
                action = .expand(delete: strokes.count - wordStart, text: text)
                reset()
                return action
            }
            if !(mode == .toLatinOnly && b == .enter) { action = turn.map(finishTurned) ?? (wordOver ? .none : finishWord(last: true)) }
            if action == .none { action = withdraw() }
            guess = nil
        }
        if b == .space { strokes.append(Stroke(code: 49, shift: false, caps: false, lang: lang)) }
        decided = turned || locked ? wordStart : nil
        wordStart = strokes.count
        locked = false; rejecting = false; turned = false; turn = nil; flips = 0
        return action
    }

    /// Знак, который не буква ни в одной раскладке: цифра, дефис, скобка.
    private func sign(_ s: Stroke) -> Action {
        before = nil
        var action = Action.none
        if !Detector.isDigit(detector.layouts.char(s, lang)), strokes.count > wordStart {
            action = turn.map { reread($0, final: true, pending: 0) } ?? (wordOver ? .none : finishWord(last: false, next: s))
            if let t = turn, t.at == strokes.count, byHabit(t, [s]) { lang = t.from; ours = true }
            turn = nil
        }
        var t = s
        t.lang = lang
        strokes.append(t)
        return action
    }

    /// Первое слово трогать нельзя, а из него ещё ничего не видно.
    public var expectsBlind: Bool { blind && strokes.isEmpty }
    /// Сейчас набирают то самое слово. Кто стирает память посреди слова, пометку сохраняет.
    public var inBlindWord: Bool { isBlind(wordStart) }
    /// Слово с номера `start` — то самое, начало которого неизвестно.
    @inline(__always) private func isBlind(_ start: Int) -> Bool { blind && start == 0 }

    private var mayAct: Bool {
        autoSwitch && !locked && !isBlind(wordStart) && (mode == .full || (mode == .toLatinOnly && lang == .ru))
    }

    /// Можно ли по правилу программы самим писать на этом языке.
    private func may(_ l: Lang) -> Bool { autoSwitch && (mode == .full || (mode == .toLatinOnly && l == .en)) }

    // MARK: Язык сменили посреди слова

    // Пороги подобраны на выборке из словаря; слова вне её — строки «отложенные» в selftest toggle.
    private static let seam: Float = 8              // слово из двух языков: «PDFка»
    private static let unfamiliar: Float = 14       // чтения нет в словаре, или из двух языков так слов не составляют
    private static let ending = 5                   // букв в русском окончании
    private static let against: Float = 18          // человек сменил язык сам, а верным оказался прежний
    private static let guessed: Float = 25          // догадка Glyph словом не стала, и человек вернул язык: «fcn» → «аст» → «fcntl»
    private static let whole: Float = 6             // язык сменили после последней буквы: скорее ради следующего слова. Для слов до двух букв — `regret`
    // Перевес, чтобы не ждать конца слова.
    private static let sure: Float = 6              // в пользу языка, который выбрал человек
    private static let insist: Float = 20           // против его выбора

    /// Есть ли что решать: перед нажатием стоят буквы, и вся эта часть слова на прежнем языке.
    /// Часть до знака, «html-» или «по-», решена, когда его набрали; пересматривается она, только если правка Glyph словом не стала.
    private func turnedWord(_ start: Int, _ at: Int, from: Lang, fixed: Bool, ours: Bool, _ earlier: [Doubt]) -> Turn? {
        if isBlind(start) { return nil }
        let sign = !detector.isLetterKey(strokes[at - 1])
        if sign, !fixed || slice(start, at, { detector.read($0, as: from, complete: true) }).known { return nil }
        let a = sign ? start : lastSegment(start, at) ?? start
        guard strokes[a..<at].allSatisfy({ $0.lang == from }) else { return nil }
        return Turn(start: a, at: at, from: from, to: from.other, fixed: fixed, ours: ours, earlier: earlier)
    }

    /// Слово перед этим местом: исправил ли его Glyph и вышло ли при этом настоящее слово. В программном коде правка сомнительна всегда.
    private func lastWord(before at: Int) -> (fixed: Bool, word: Bool) {
        var end = at
        while end > 0, isSpace(end - 1) { end -= 1 }
        guard let u = undo, u.capital == nil, let last = u.flipped.last, last.lowerBound >= startOfWord(before: end), last.lowerBound < end else { return (false, false) }
        return (true, code == 0 && slice(last.lowerBound, end) { detector.read($0, as: u.from.other, complete: true) }.known)
    }

    /// После смены языка не набрано ни одной буквы нового языка: слово кончилось раньше, а дальше только знаки.
    private func onlySigns(_ r: Range<Int>, _ new: Lang) -> Bool { !strokes[r].contains { detector.isLetter($0, new) } }
    /// Язык нажали посреди слова, уведомления ещё нет, а набраны одни знаки: «ты⌘,». Судить «тыб» рано, решит уведомление.
    private var wordOver: Bool {
        guard awaiting, let m = mark, m > wordStart, m < strokes.count else { return false }
        return onlySigns(m..<strokes.count, lang.other)
    }

    /// Нажатые клавиши — истина, а чтений у них три: целиком на новом языке, целиком на прежнем, как набрано.
    /// Выбирает лучшее и меняет раскладку нажатий. До конца слова — только при явном перевесе.
    /// Пока на новом языке не набрано ни одной буквы, язык сменили после конца слова. Тогда судится только слово, а знаки за ним,
    /// хотя бы на другом языке их клавиши и были буквами («ты⌘,» — не «тыб»), остаются на новом языке.
    private func weigh(_ t: Turn, _ end: Int, final: Bool) {
        guard !looksSecret(startOfWord(before: t.at)..<end) else { return }
        let bare = onlySigns(t.at..<end, t.to)
        if bare, !final { return }
        let stop = bare ? t.at : end
        func read(_ a: Int, _ b: Int, _ l: Lang, _ complete: Bool) -> Detector.Reading { slice(a, b) { detector.read($0, as: l, complete: complete) } }
        func cost(_ r: Detector.Reading) -> Float { r.bits + (r.known && !r.oddCapitals ? 0 : Self.unfamiliar) }
        let new = read(t.start, stop, t.to, final), old = read(t.start, stop, t.from, final), head = read(t.start, t.at, t.from, true)
        var n = cost(new), o = cost(old), m: Float
        var odd: Float = 0                  // так слов из двух языков не составляют
        if t.fixed, !old.known, !head.known { n -= Self.guessed }
        for d in t.earlier where d.adjacent { n -= d.delta }        // начало набрано не в той раскладке — тогда понятны и они
        if !bare {
            let tail = read(t.at, stop, t.to, final)
            m = head.bits + tail.bits + Self.seam
            // Русское окончание приставляют к латинскому имени: «PDFка», «Telegramом». Одна буква — не имя, «стame» и «ukоссарии» — не слова.
            if t.at - t.start == 1 || (t.from == .ru ? tail.letters > 1 && !new.oddCapitals : tail.letters > Self.ending) { odd = Self.unfamiliar }
            if !t.fixed, !t.ours { o += Self.against }
        } else {
            m = o; o = .infinity
            n += t.at - t.start > 2 ? Self.whole : Self.regret
            // «боеву⌘ю», «башня⌘х»: язык включил Glyph, а «ю» и «х» на английской раскладке — знаки. Прежнее чтение — только слово из словаря,
            // а если и без последней буквы это слово, то с запасом: «модель⌘.» — точка, а не «моделью».
            if t.at < end, t.fixed || t.ours, case let longer = read(t.start, end, t.from, final), longer.known {
                o = cost(longer) + (head.known ? Self.whole : 0) - strokes[t.at..<end].reduce(0) { $0 + detector.trailing($1, t.to) }
            }
        }
        if !may(t.to) || refused(t.start, stop, t.to) { n = .infinity }
        if !may(t.from) || refused(t.start, end, t.from) { o = .infinity }
        if n + (final ? 0 : Self.sure) < min(o, m + odd) { choose(t, end, t.to, t.to) }
        else if o + (final ? 0 : Self.insist) < min(n, final ? m + odd : m) { choose(t, end, t.from, t.from) }
        else if final, may(t.from), may(t.to) { choose(t, end, t.from, bare && byHabit(t, strokes[t.at..<end]) ? t.from : t.to) }
    }

    /// «привет⌘,» — запятая, а не «?»: прежний язык включил Glyph, сменили его по привычке, и слово ещё не кончилось.
    private func byHabit(_ t: Turn, _ signs: some Sequence<Stroke>) -> Bool {
        func cost(_ l: Lang) -> Float { signs.reduce(0) { $0 + detector.trailing($1, l) } }
        return (t.fixed || t.ours) && cost(t.from) < cost(t.to)
    }

    /// Ставит чтение: до смены языка — `head`, после — `tail`. На языке `tail` человек продолжит печатать.
    private func choose(_ t: Turn, _ end: Int, _ head: Lang, _ tail: Lang) {
        let word = startOfWord(before: t.at), start = head == t.to ? spread(word, t.start, in: t.from) : t.start
        guard strokes[start..<t.at].contains(where: { $0.lang != head }) || strokes[t.at..<end].contains(where: { $0.lang != tail }) else { return }
        for i in start..<t.at { strokes[i].lang = head }
        if start == word { for d in t.earlier { for i in d.range { strokes[i].lang = head } } }
        for i in t.at..<(tail == t.from ? strokes.count : end) { strokes[i].lang = tail }
        if t.at < end, lang != tail { lang = tail; ours = true }
        mark = nil; undo = nil
        if head == t.to { late = true }
        guard turn != nil else { return }                       // слово кончилось раньше, чем пришло уведомление
        turn!.shown = true
        if t.fixed, head == t.to { locked = true; turn = nil }  // Glyph ошибся, и человек его поправил: больше не трогать
    }

    private func reread(_ t: Turn, final: Bool, pending: Int) -> Action {
        if let m = mark, m > t.at { return .none }              // язык нажали второй раз: это приказ, решать больше нечего
        let start = t.earlier.first?.range.lowerBound ?? wordStart, shown = strokes[start...].map(\.lang)
        weigh(t, strokes.count, final: final)
        return redraw(start, shown, pending: pending)
    }

    /// Конец слова, посреди которого сменили язык.
    private func finishTurned(_ t: Turn) -> Action {
        let ahead = !t.fixed && onlySigns(t.at..<strokes.count, t.to)
        let action = reread(t, final: true, pending: 0)
        caution = ahead ? 6 : 0
        note(strokes[t.start].lang)
        confirm(counting: false)
        return action == .none ? capitals() : action
    }

    /// Исправленное слово пользователь просил не трогать.
    private func refused(_ a: Int, _ b: Int, _ target: Lang) -> Bool {
        !never.isEmpty && Self.learnable(text(a, b, as: target.other)).map(never.contains) == true
    }

    /// Правка, после которой экран снова совпадёт с памятью. `shown` — раскладки нажатий с номера `start`, как они на экране.
    /// `pending` — сколько последних нажатий ещё не дошли до приложения.
    private func redraw(_ start: Int, _ shown: [Lang], pending: Int) -> Action {
        let end = strokes.count - pending
        guard let first = (start..<end).first(where: { detector.layouts.char(strokes[$0], shown[$0 - start]) != detector.layouts.char(strokes[$0], strokes[$0].lang) }) else { return .none }
        return .edit(Edit(delete: end - first, insert: first..<end, automatic: true))
    }

    // MARK: Решение о слове

    /// `last` — после слова пробел или Enter; иначе это часть перед знаком `next`, и слово ещё продолжится.
    private func finishWord(last: Bool, next: Stroke? = nil) -> Action {
        let from = runStart(), end = strokes.count
        let e = extra(from), whole = !(wordStart == 0 && firstCaution > 0) && !continues(from)
        if last { caution = 0 }
        if last, rejecting { reject(text(wordStart, end)) }
        guard mayAct, flips < 2, from < end, !looksSecret() else { if last { confirm(counting: false) }; return .none }

        let inCode = looksLikeCode(wordStart, end, next: next)
        if looksLikeCode(from, end) { code = 4 } else if last, code > 0 { code -= 1 }
        var v = slice(from, end) { detector.judge($0, current: lang, extra: e, whole: whole) }
        if inCode { v.delta -= v.signs }
        if wordStart == 0, firstCaution > 0, v.letters == 2 { v.needed += Self.shortEnding }
        if v.longest <= 4, code > 0 || inCode {
            v.needed += 10
        } else if v.letters <= 2, ours || late, seenEn + seenRu > 0, !strokes[from].shift || startsSentence(from), v.needed - e <= Self.shortWord {
            // Раскладку включил Glyph, или человек уже спохватывался поздно: он печатает вслепую, и в «ставим docker b» последняя буква — «и».
            // О языке говорят только частоты и строка: чем больше в ней слов на нынешнем языке против другого, тем нужнее перевес.
            let (same, other) = lang == .en ? (seenEn, seenRu) : (seenRu, seenEn)
            v.needed = min(v.needed, Self.link + Self.oneSided * max(0, log2(Float(same + 1) / Float(other + 1))))
        }
        var word = from..<end
        if let seg = lastSegment(from, end) {
            // «html-cnhfybwf»: первая часть верна, исправить нужно только последнюю
            let w = slice(seg, end) { detector.judge($0, current: lang, extra: e + 3 + (inCode ? Self.codeCaution : 0), whole: false) }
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
            let lone = v.letters == 1 && strokes[from].shift && !startsSentence(from)
            if !lone { doubts.append(Doubt(range: from..<(end - v.keepLast), delta: v.delta, adjacent: true, chosen: e >= 6)) }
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
    private func spread(_ from: Int, _ seg: Int, in l: Lang? = nil) -> Int {
        let l = l ?? lang
        var start = seg
        while start > from {
            var a = start - 1
            while a > from, !detector.isLetterKey(strokes[a - 1]) { a -= 1 }       // знаки между частями
            let signs = a
            while a > from, detector.isLetterKey(strokes[a - 1]) { a -= 1 }        // сама часть
            if a == signs { return from }
            if signs - a == 1 {
                // Одна буква перед дефисом: «e-mail» и «я-то» целиком, но «x-координата» — только второе слово.
                guard l == .ru || Self.loneRussian.contains(LanguageModel.letter(detector.layouts.char(strokes[a], .ru), .ru)) else { return start }
                start = a
                continue
            }
            if slice(a, signs, { detector.judge($0, current: l, extra: 0) }).delta <= 0 { return start }
            start = a
        }
        return start
    }

    /// Похоже на пароль, ключ или артикул: «kT7$hj2», «aB3xQ9». Такое не исправляется и не запоминается.
    private func looksSecret(_ word: Range<Int>? = nil) -> Bool {
        var upper = 0, lower = 0, digits = 0, digitRuns = 0, symbols = 0, ats = 0
        var mixed = false                               // цифры между буквами: «a5b»
        var lettersInRun = false, digitAfterLetter = false, prevDigit = false, firstLetter = true, laterUpper = false
        let start = word?.lowerBound ?? wordStart, end = word?.upperBound ?? strokes.count
        for i in start..<end {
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
                case 0x40 where i > start && i + 1 < end: ats += 1                             // @ в адресе почты
                case 0x21, 0x23, 0x24, 0x25, 0x5E, 0x26, 0x2A, 0x5F, 0x2B, 0x3D:                    // ! # $ % ^ & * _ + =
                    if i > start && i + 1 < end { symbols += 1 }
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
        let old = lang, target = lang.other, wasOurs = ours
        var flipped: [Range<Int>] = []
        if lookBack { flipped = doubtful(before: word.lowerBound).map(\.range) }
        flipped.append(word)
        doubts.removeAll(keepingCapacity: true)
        let first = apply(flipped, target)
        lang = target
        if let m = mark, m > word.lowerBound { late = true }        // посреди этого слова человек и сам нажал смену языка
        mark = nil
        ours = true
        flips += 1
        caution = 0        // раскладку сменил Glyph, человек печатает вслепую: следующее слово судить как обычно
        let end = strokes.count - pending
        undo = Undo(flipped: flipped, end: strokes.count, capital: nil, from: old, ours: wasOurs)
        let begin = min(first, end)
        return .edit(Edit(delete: end - begin, insert: begin..<end, automatic: true))
    }

    /// Сомнительные слова перед словом с номера `start`. Если оно набрано не в той раскладке, то и они тоже.
    private func doubtful(before start: Int) -> [Doubt] {
        doubts.filter { strokes[$0.range.lowerBound].lang == lang && $0.range.upperBound <= start && start - $0.range.lowerBound <= Self.maxLookBack && ($0.adjacent || $0.delta >= 6) }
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
        lang = back; ours = u.ours
        mark = nil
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
        mark = nil; turn = nil; before = nil; guess = nil
        caution = 6
        ours = false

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
        undo = Undo(flipped: [w..<end], end: end, capital: w + 1, from: lang, ours: ours)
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

    /// Слово с номера `start` — первое в строке или после точки: заглавная буква здесь обычна, а не задумана, как в «plan B».
    private func startsSentence(_ start: Int) -> Bool {
        func char(_ i: Int) -> UInt16 { detector.layouts.char(strokes[i], strokes[i].lang) }
        var i = start
        while i > 0, isSpace(i - 1) { i -= 1 }
        if i == 0 { return true }
        while i > 0, [0x22, 0x27, 0x29, 0xBB].contains(char(i - 1)) { i -= 1 }         // " ' ) »
        return i > 0 && [0x2E, 0x21, 0x3F, 0x2026].contains(char(i - 1))               // . ! ? …
    }

    /// Начало последнего куска слова, набранного в текущей раскладке.
    private func runStart() -> Int {
        var i = strokes.count
        while i > wordStart, strokes[i - 1].lang == lang { i -= 1 }
        return i
    }

    /// Раскладку сменили посреди слова — это продолжение, а не новое слово: нужна осторожность.
    private func extra(_ from: Int) -> Float {
        let c = wordStart == 0 ? max(caution, firstCaution) : caution
        return continues(from) ? c + 8 : c
    }

    /// Прямо перед `from` в том же слове стоит буква: раскладку сменили посреди слова.
    private func continues(_ from: Int) -> Bool { from > wordStart && detector.isLetter(strokes[from - 1], strokes[from - 1].lang) }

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
        if wordStart > 0 { blind = false }                                  // первое слово уже забыто
        wordStart = max(0, wordStart - cut)
        doubts.removeAll(keepingCapacity: true)
        undo = nil; before = nil; decided = nil; guess = nil
        if let m = mark { mark = m < cut ? nil : m - cut }
        if let t = turn { if t.start < cut { turn = nil } else { turn!.start -= cut; turn!.at -= cut; turn!.earlier = [] } }
    }
}
