// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RunTrackCore",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "RunTrackCore", targets: ["RunTrackCore"])
    ],
    targets: [
        // Resources/<language>.lproj/Localizable.strings hold the translations (German so far).
        .target(name: "RunTrackCore", resources: [.process("Resources")]),
        .testTarget(name: "RunTrackCoreTests", dependencies: ["RunTrackCore"])
    ]
)
