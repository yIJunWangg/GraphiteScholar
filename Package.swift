// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "GraphiteScholar",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "GraphiteScholar", targets: ["GraphiteScholar"])
    ],
    targets: [
        .executableTarget(
            name: "GraphiteScholar",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreML"),
                .linkedFramework("ImageIO"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Quartz"),
                .linkedFramework("Vision"),
                .linkedFramework("WebKit")
            ]
        ),
        .testTarget(
            name: "GraphiteScholarTests",
            dependencies: ["GraphiteScholar"]
        )
    ]
)
