// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SomnisStudio",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "SomnisStudio", targets: ["SomnisStudio"])],
    targets: [
        .target(name: "StudioCore"),
        .executableTarget(name: "SomnisStudio", dependencies: ["StudioCore"],
                          linkerSettings: [.linkedFramework("AVKit")]),
        .testTarget(name: "StudioCoreTests", dependencies: ["StudioCore"]),
        .testTarget(name: "StudioStateTests", dependencies: ["StudioCore", "SomnisStudio"])
    ]
)
