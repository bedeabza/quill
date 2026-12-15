// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "quill",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.7.0"),
    ],
    targets: [
        .target(name: "QuillEchoDSP", exclude: ["vendor/COPYING", "vendor/README.quill"],
            cSettings: [.headerSearchPath("vendor"), .define("FLOATING_POINT"),
                        .define("USE_KISS_FFT"), .define("EXPORT", to: ""), .define("VAR_ARRAYS")]),
        .target(name: "QuillObjC"),
        .testTarget(name: "quillTests", dependencies: ["quill", "QuillObjC"]),
        .executableTarget(
            name: "quill",
            dependencies: [
                "QuillEchoDSP",
                "QuillObjC",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            exclude: ["Info.plist"],
            // SwiftPM stamps the deployment target as the SDK version (sdk 15.0), which makes
            // AppKit draw the macOS 15 look; stamp SDK 26.0 to get the current look, keeping minos 15.0.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-platform_version", "-Xlinker", "macos",
                                           "-Xlinker", "15.0", "-Xlinker", "26.0"])]
        ),
    ]
)
