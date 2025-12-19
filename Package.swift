// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MiniMP3Player",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
        .tvOS(.v18),
        .watchOS(.v11),
        .visionOS(.v2)
    ],
    products: [
        .library(name: "MiniMP3", targets: ["MiniMP3"]),
        .executable(name: "RadioCLI", targets: ["RadioCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.2.0")
    ],
    targets: [
        .target(
            name: "CMinimp3",
            path: "Sources/CMinimp3",
            sources: ["minimp3_impl.c"],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include")
            ]
        ),
        .target(
            name: "MiniMP3",
            dependencies: [
                "CMinimp3",
                .product(name: "Atomics", package: "swift-atomics")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "RadioCLI",
            dependencies: ["MiniMP3"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
