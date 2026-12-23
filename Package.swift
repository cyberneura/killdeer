// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "Killdeer",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "KilldeerCore", targets: ["KilldeerCore"]),
        .executable(name: "killdeer", targets: ["KilldeerCLI"]),
        .executable(name: "killdeer-app", targets: ["KilldeerApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: [
        .target(name: "KilldeerCore"),
        .executableTarget(
            name: "KilldeerCLI",
            dependencies: ["KilldeerCore"]
        ),
        .executableTarget(
            name: "KilldeerApp",
            dependencies: [
                "KilldeerCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            exclude: ["Info.plist"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Sources/KilldeerApp/Info.plist",
                    // Where make-app.sh puts Sparkle.framework.
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path/../Frameworks"
                ])
            ]
        ),
        .testTarget(
            name: "KilldeerCoreTests",
            dependencies: ["KilldeerCore"]
        )
    ]
)
