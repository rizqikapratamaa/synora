// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Synora",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "SynoraCore",
            targets: ["SynoraCore"]
        ),
        .executable(
            name: "Synora",
            targets: ["Synora"]
        )
    ],
    targets: [
        .target(
            name: "SynoraCore",
            path: "Synora",
            exclude: [
                "App/SynoraApp.swift",
                "Resources/AppIcon.icns",
                "Resources/Info.plist"
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("Security"),
                .linkedFramework("Network"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
                .linkedFramework("Vision"),
                .linkedFramework("PDFKit"),
                .linkedFramework("ImageIO"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Charts")
            ]
        ),
        .executableTarget(
            name: "Synora",
            dependencies: ["SynoraCore"],
            path: "Synora/App",
            exclude: ["AppContainer.swift"],
            sources: ["SynoraApp.swift"]
        ),
        .testTarget(
            name: "SynoraTests",
            dependencies: ["SynoraCore"],
            path: "Tests/SynoraTests"
        )
    ]
)
