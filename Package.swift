// swift-tools-version: 6.2
import PackageDescription

var targets: [Target] = [
    .target(name: "CaptureCore"),
    .testTarget(name: "CaptureCoreTests", dependencies: ["CaptureCore"])
]
#if os(macOS)
targets.append(.executableTarget(name: "LiveCaptions", dependencies: ["CaptureCore"]))
#endif

let package = Package(
    name: "LiveCaptions",
    platforms: [.macOS(.v26)],
    targets: targets,
    swiftLanguageModes: [.v5]
)
