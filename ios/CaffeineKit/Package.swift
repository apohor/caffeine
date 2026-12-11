// swift-tools-version:5.9
// CaffeineKit: the app's logic that needs no device or UI (the machine's live protocol, the two scales' Bluetooth messages, shot
// recording and metrics, the coach API). CI runs its tests on the Mac with `swift test`, and the app links it.
import PackageDescription

let package = Package(
    name: "CaffeineKit",
    platforms: [.iOS("17.4"), .macOS(.v14)],
    products: [
        .library(name: "CaffeineKit", targets: ["CaffeineKit"]),
    ],
    targets: [
        .target(name: "CaffeineKit"),
        .testTarget(name: "CaffeineKitTests", dependencies: ["CaffeineKit"]),
    ]
)
