// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "MiniRTS",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "MiniRTS",
            resources: [.process("Shaders.metal"), .process("Assets")],
            linkerSettings: [.linkedFramework("Network"), .linkedFramework("AVFoundation"), .linkedLibrary("sqlite3")]
        )
    ]
)
