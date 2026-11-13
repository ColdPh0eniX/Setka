// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Setka",
    defaultLocalization: "ru",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Setka", targets: ["SetkaApp"]),
        // ВАЖНО: имя не "setka" — на регистронезависимой APFS оно
        // совпало бы с бинарником приложения "Setka".
        .executable(name: "setka-cli", targets: ["SetkaCLI"]),
    ],
    targets: [
        .target(
            name: "SetkaCore",
            path: "Sources/SetkaCore"
        ),
        .executableTarget(
            name: "SetkaApp",
            dependencies: ["SetkaCore"],
            path: "Sources/SetkaApp",
            resources: [.copy("Resources")]
        ),
        .executableTarget(
            name: "SetkaCLI",
            dependencies: ["SetkaCore"],
            path: "Sources/SetkaCLI"
        ),
        .testTarget(
            name: "SetkaAppTests",
            dependencies: ["SetkaApp"],
            path: "Tests/SetkaAppTests"
        ),
        .testTarget(
            name: "SetkaCoreTests",
            dependencies: ["SetkaCore"],
            path: "Tests/SetkaCoreTests"
        ),
    ]
)
