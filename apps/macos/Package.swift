// swift-tools-version:5.9
// App de escritorio de Dixi Tower para macOS: ventana con el panel e ícono en la barra de menú.
import PackageDescription

let package = Package(
    name: "DixiTower",
    platforms: [.macOS(.v13)],
    targets: [
        // Lógica pura (sin AppKit), probada con `swift test`
        .target(name: "DixiTowerCore", path: "Sources/DixiTowerCore"),
        .executableTarget(name: "DixiTower", dependencies: ["DixiTowerCore"], path: "Sources/DixiTower"),
        .testTarget(name: "DixiTowerCoreTests", dependencies: ["DixiTowerCore"], path: "Tests/DixiTowerCoreTests"),
    ]
)
