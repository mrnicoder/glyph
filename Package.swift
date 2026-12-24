// swift-tools-version:5.9
// Ни одной внешней зависимости: всё, что исполняется, лежит в этой папке.
import PackageDescription

let package = Package(
    name: "Tumbler",
    platforms: [.macOS(.v14)],
    dependencies: [],
    targets: [
        .target(name: "Core"),                                               // распознавание, без окон и системы
        .target(name: "Input", dependencies: ["Core"]),                      // клавиатура и раскладки
        .executableTarget(name: "Tumbler", dependencies: ["Core", "Input"]), // само приложение
        // Ниже — инструменты для проверки, в приложение не входят.
        .executableTarget(name: "modelbuilder", dependencies: ["Core"]),
        .executableTarget(name: "selftest", dependencies: ["Core"]),
        .executableTarget(name: "livetest", dependencies: ["Core", "Input"]),
        .executableTarget(name: "realtest", dependencies: ["Core", "Input"]),
        .executableTarget(name: "apptest", dependencies: ["Core", "Input"]),
    ]
)
