// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "swiftui-preview-cli",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "swiftui-preview-cli", targets: ["SwiftUIPreviewCLI"])
    ],
    targets: [
        .executableTarget(
            name: "SwiftUIPreviewCLI",
            path: "Sources/SwiftUIPreviewCLI"
        )
    ]
)
