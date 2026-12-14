// swift-tools-version:5.9
import PackageDescription

// The engine and the store stay in Shared/ (the single source of truth, also
// built by Theos and the Makefiles). The C and Objective-C targets below are
// directories of checked-in symlinks into Shared/, because SwiftPM wants a
// target's sources and public headers under one directory.
let package = Package(
    name: "TimbreKit",
    platforms: [.macOS(.v13), .iOS(.v15)],
    products: [
        .library(name: "TimbreKit", targets: ["TimbreKit"])
    ],
    targets: [
        .target(
            name: "GEQCore",
            path: "TimbreKit/Sources/GEQCore",
            publicHeadersPath: "include"
        ),
        .target(
            name: "TimbreStoreObjC",
            dependencies: ["GEQCore"],
            path: "TimbreKit/Sources/TimbreStoreObjC",
            publicHeadersPath: "include"
        ),
        .target(
            name: "TimbreKit",
            dependencies: ["GEQCore", "TimbreStoreObjC"],
            path: "TimbreKit/Sources/TimbreKit"
        ),
        .testTarget(
            name: "TimbreKitTests",
            dependencies: ["TimbreKit"],
            path: "TimbreKit/Tests/TimbreKitTests"
        ),
    ]
)
