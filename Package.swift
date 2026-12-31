// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "thread-deck",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "thread-deck", targets: ["ThreadDeck"])],
    targets: [
        .executableTarget(name: "ThreadDeck"),
        .testTarget(name: "ThreadDeckTests", dependencies: ["ThreadDeck"])
    ]
)
