// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ThermalWatch",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "ThermalWatch", path: "Sources/ThermalWatch")
    ]
)
