// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PanelFlow",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "PanelFlow", targets: ["PanelFlow"])
    ],
    targets: [
        .executableTarget(
            name: "PanelFlow",
            path: "Sources/PanelFlow",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Vision"),
                .linkedFramework("CoreML"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "PanelFlowTests",
            dependencies: ["PanelFlow"],
            path: "Tests/PanelFlowTests"
        )
    ]
)
