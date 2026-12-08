// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RunTrackCore",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "RunTrackCore", targets: ["RunTrackCore"])
    ],
    targets: [
        .target(name: "RunTrackCore"),
        .testTarget(name: "RunTrackCoreTests", dependencies: ["RunTrackCore"])
    ]
)
