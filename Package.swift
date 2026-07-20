// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "MiniRTS",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "CSharedUI",
            path: "Sources/CSharedUI",
            publicHeadersPath: "include"
        ),
        .target(
            name: "CENet",
            path: "Vendor/ENet",
            exclude: [
                "ChangeLog", "CMakeLists.txt", "Doxyfile", "DoxygenLayout.xml",
                "LICENSE", "Makefile.am", "README", "configure.ac", "docs",
                "enet.dsp", "enet_dll.cbp", "libenet.pc.in", "premake4.lua"
            ],
            sources: [
                "callbacks.c", "compress.c", "host.c", "list.c", "packet.c",
                "peer.c", "protocol.c", "unix.c", "win32.c"
            ],
            publicHeadersPath: "include",
            cSettings: [
                .define("_WINSOCK_DEPRECATED_NO_WARNINGS", .when(platforms: [.windows]))
            ],
            linkerSettings: [
                .linkedLibrary("winmm", .when(platforms: [.windows])),
                .linkedLibrary("ws2_32", .when(platforms: [.windows]))
            ]
        ),
        .target(
            name: "MiniRTSCore",
            dependencies: ["CENet"]
        ),
        .target(
            name: "CWindowsFrontend",
            dependencies: ["CSharedUI"],
            path: "Sources/CWindowsFrontend",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("d3d11", .when(platforms: [.windows])),
                .linkedLibrary("d3dcompiler", .when(platforms: [.windows])),
                .linkedLibrary("dxgi", .when(platforms: [.windows])),
                .linkedLibrary("mfplat", .when(platforms: [.windows])),
                .linkedLibrary("mfuuid", .when(platforms: [.windows])),
                .linkedLibrary("ole32", .when(platforms: [.windows])),
                .linkedLibrary("oleaut32", .when(platforms: [.windows])),
                .linkedLibrary("shlwapi", .when(platforms: [.windows])),
                .linkedLibrary("gdi32", .when(platforms: [.windows])),
                .linkedLibrary("user32", .when(platforms: [.windows])),
                .linkedLibrary("windowscodecs", .when(platforms: [.windows]))
            ]
        ),
        .executableTarget(
            name: "MiniRTS",
            dependencies: ["MiniRTSCore", "CSharedUI"],
            resources: [.process("Shaders.metal"), .process("Assets")],
            linkerSettings: [.linkedFramework("AVFoundation"), .linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "MiniRTSWindows",
            dependencies: ["MiniRTSCore", "CWindowsFrontend"],
            path: "Sources/MiniRTSWindows"
        ),
        .executableTarget(
            name: "MiniRTSRelay",
            dependencies: ["MiniRTSCore"],
            path: "Sources/MiniRTSRelay"
        ),
        .executableTarget(
            name: "ProtocolTests",
            dependencies: ["MiniRTSCore", "CSharedUI"],
            path: "Tests/MiniRTSCoreTests"
        ),
        .executableTarget(
            name: "RunTests",
            path: "Tests/MiniRTSTests",
            sources: ["TestConversion.swift"]
        )
    ],
    cxxLanguageStandard: .cxx14
)
