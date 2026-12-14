// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AndroidMirror",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "AndroidMirror", targets: ["AndroidMirror"])
    ],
    targets: [
        .executableTarget(
            name: "AndroidMirror",
            path: "Sources/AndroidMirror"
        )
    ]
)
