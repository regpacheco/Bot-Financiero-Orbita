// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OrbitaMac",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "OrbitaMac", targets: ["OrbitaMac"])
    ],
    targets: [
        .executableTarget(name: "OrbitaMac", path: "App")
    ]
)
