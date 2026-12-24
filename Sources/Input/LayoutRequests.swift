import Foundation

/// Просьбы к macOS включить раскладку. Она отвечает «сделано», а новую раскладку иногда показывает чуть позже,
/// особенно когда просьбы идут подряд. Поэтому результат ждём, не занимая поток. Работает в главном потоке.
public final class LayoutRequests {
    /// Раскладка и часы. Отдельно, чтобы проверять ожидание без настоящего переключения.
    public struct System {
        public var current: () -> String?
        /// false — macOS отказала сразу.
        public var select: (String) -> Bool
        public var now: () -> Double
        public var after: (Double, @escaping () -> Void) -> Void

        public init(current: @escaping () -> String?, select: @escaping (String) -> Bool,
                    now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
                    after: @escaping (Double, @escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }) {
            self.current = current; self.select = select; self.now = now; self.after = after
        }
    }

    public static let patience = 0.5
    private static let step = 0.01

    private let system: System
    private var number = 0
    /// Раскладки, которые могут мелькнуть, пока macOS выполняет наши просьбы. Пусто — ждать нечего.
    private var ours: Set<String> = []
    /// Просьбы шли внахлёст, и последняя выполнена: пора сверить раскладку с настоящей.
    public var onSettled: () -> Void = {}

    public init(_ system: System) { self.system = system }

    /// `done` не вызывается, если просьбу сменила следующая или вмешался человек.
    public func request(_ id: String, done: @escaping (Bool) -> Void) {
        number += 1
        let mine = number, overlap = !ours.isEmpty, before = system.current()
        // Пока прежняя просьба в пути, верить нынешней раскладке нельзя: она вот-вот сменится.
        if before == id, !overlap { done(true); return }
        guard system.select(id) else { ours = []; done(false); return }
        ours.insert(id)
        if let before { ours.insert(before) }
        let deadline = system.now() + Self.patience
        func look() {
            guard mine == number else { return }
            let left = deadline - system.now()
            if system.current() == id {
                if overlap, left > 0 { system.after(left) { [self] in if mine == number { ours = []; onSettled() } } } else { ours = [] }
                done(true)
            } else if left <= 0 {
                ours = []
                done(false)
            } else { system.after(min(Self.step, left), look) }
        }
        look()
    }

    /// Раскладка сменилась. true — это след наших просьб. Чужая раскладка означает выбор человека: ожидание прекращается.
    public func explains(_ id: String?) -> Bool {
        if let id, ours.contains(id) { return true }
        number += 1
        ours = []
        return false
    }
}
