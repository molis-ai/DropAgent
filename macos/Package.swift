// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "molis-drop",
    platforms: [.macOS(.v14)],
    // MIT. See LICENSE and NOTICE in the repository root.
    products: [
        .library(name: "MolisDropShelf", targets: ["MolisDropShelf"]),
        .library(name: "MolisDropIngest", targets: ["MolisDropIngest"]),
        .library(name: "MolisDropCapture", targets: ["MolisDropCapture"]),
        .library(name: "MolisDropRuntime", targets: ["MolisDropRuntime"]),
        .library(name: "MolisDropJob", targets: ["MolisDropJob"]),
        .library(name: "MolisDropTUI", targets: ["MolisDropTUI"]),
        .library(name: "MolisDropPasteboard", targets: ["MolisDropPasteboard"]),
        .executable(name: "molis-drop", targets: ["MolisDrop"]),
        .executable(name: "MolisDropCheck", targets: ["MolisDropCheck"]),
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0"),
    ],
    targets: [
        .target(
            name: "MolisDropShelf",
            path: "Packages/MolisDropShelf/Sources"
        ),
        .target(
            name: "MolisDropCapture",
            path: "Packages/MolisDropCapture/Sources",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("WebKit"),
                .linkedFramework("ScreenCaptureKit"),
            ]
        ),
        .target(
            name: "MolisDropIngest",
            dependencies: ["MolisDropShelf", "MolisDropCapture"],
            path: "Packages/MolisDropIngest/Sources",
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .target(
            name: "MolisDropRuntime",
            path: "Packages/MolisDropRuntime/Sources"
        ),
        .target(
            name: "MolisDropJob",
            dependencies: ["MolisDropShelf", "MolisDropRuntime"],
            path: "Packages/MolisDropJob/Sources",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ImageIO"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Vision"),
            ]
        ),
        .target(
            name: "MolisDropTUI",
            dependencies: ["MolisDropShelf", "MolisDropRuntime"],
            path: "Packages/MolisDropTUI/Sources"
        ),
        .target(
            name: "MolisDropPasteboard",
            dependencies: ["MolisDropShelf"],
            path: "Packages/MolisDropPasteboard/Sources",
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .executableTarget(
            name: "MolisDropCheck",
            dependencies: [
                "MolisDropShelf",
                "MolisDropIngest",
                "MolisDropCapture",
                "MolisDropRuntime",
                "MolisDropJob",
                "MolisDropTUI",
                "MolisDropPasteboard",
            ],
            path: "Check"
        ),
        .executableTarget(
            name: "MolisDrop",
            dependencies: [
                "MolisDropShelf",
                "MolisDropIngest",
                "MolisDropRuntime",
                "MolisDropJob",
                "MolisDropTUI",
                "MolisDropPasteboard",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            path: "App",
            exclude: ["Info.plist", "molis-drop.entitlements"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("PDFKit"),
            ]
        ),
    ]
)
