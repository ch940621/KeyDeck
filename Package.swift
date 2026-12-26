// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KeyDeck",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "KeyDeck", targets: ["KeyDeck"])
    ],
    targets: [
        .executableTarget(
            name: "KeyDeck",
            path: "Sources/KeyDeck",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)
