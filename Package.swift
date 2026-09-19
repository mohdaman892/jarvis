// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "JarvisMac",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "JarvisMac", targets: ["JarvisMac"])
    ],
    targets: [
        .executableTarget(name: "JarvisMac")
    ]
)
