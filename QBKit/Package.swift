// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "QBKit",
    platforms: [.iOS("27.0"), .macOS("26.0")],
    products: [.library(name: "QBKit", targets: ["QBKit"])],
    targets: [
        .target(name: "QBKit"),
        .testTarget(name: "QBKitTests", dependencies: ["QBKit"]),
    ]
)
