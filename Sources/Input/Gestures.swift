import CoreGraphics
import Foundation

/// Чем исправлять последнее слово.
public enum HotKey: String, Codable, CaseIterable, Sendable {
    case option, rightOption, control, rightCommand, doubleShift, none
}

public enum Gesture: Sendable { case convert, changeCase, transliterate }

/// Узнаёт короткое нажатие одних только модификаторов: ⌥, ⌥⇧, ⌥⌃.
/// Обычные сочетания вроде ⌥← или ⌘C не задевает: любая клавиша или щелчок отменяют жест.
public struct GestureRecognizer {
    private static let watched: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
    private static let limit = Clock.ticks(0.45)

    private var union: CGEventFlags = []
    private var codes: Set<Int64> = []
    private var began: UInt64 = 0
    private var spoiled = false
    private var lastShift: UInt64 = 0

    public init() {}
    public mutating func spoil() { spoiled = true; lastShift = 0 }

    /// `now` — время нажатия в единицах `Clock`.
    public mutating func flags(_ f: CGEventFlags, code: Int64, hotKey: HotKey, extra: Bool, now: UInt64) -> Gesture? {
        let held = f.intersection(Self.watched)
        if code == 57 || code == 63 { return nil }      // Caps Lock и fn живут своей жизнью
        if !held.isEmpty {
            if union.isEmpty { began = now; spoiled = false; codes = [] }
            union.formUnion(held)
            codes.insert(code)
            return nil
        }
        defer { union = []; codes = [] }
        guard !union.isEmpty, !spoiled, now - began < Self.limit else { lastShift = 0; return nil }

        let shift = union == .maskShift, previous = lastShift
        lastShift = shift ? now : 0
        if extra, union == [.maskAlternate, .maskShift] { return .changeCase }
        if extra, union == [.maskAlternate, .maskControl] { return .transliterate }
        switch hotKey {
        case .option: return union == .maskAlternate ? .convert : nil
        case .rightOption: return union == .maskAlternate && codes == [61] ? .convert : nil
        case .control: return union == .maskControl ? .convert : nil
        case .rightCommand: return union == .maskCommand && codes == [54] ? .convert : nil
        case .doubleShift:
            // Третий ⇧ подряд начинает новую пару, а не отменяет только что сделанное.
            if shift, previous != 0, now - previous < Self.limit { lastShift = 0; return .convert }
            return nil
        case .none: return nil
        }
    }
}
