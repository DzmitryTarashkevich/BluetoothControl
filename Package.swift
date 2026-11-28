// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BluetoothControl",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .executableTarget(
            name: "BluetoothControl",
            dependencies: ["BluetoothPairingUI", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/BluetoothControl",
            // Embed Info.plist into __TEXT,__info_plist so NSBluetoothAlwaysUsageDescription
            // travels with the binary (TCC reads it reliably; avoids the privacy-violation
            // abort seen when the loose binary isn't associated with the bundle plist).
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path/../Frameworks",
                ])
            ]
        ),
        .target(
            name: "BluetoothPairingUI",
            linkerSettings: [.linkedFramework("IOBluetoothUI")]
        ),
        .executableTarget(
            name: "BatteryProbe",
            path: "Sources/BatteryProbe"
        ),
        .testTarget(
            name: "BluetoothControlTests",
            dependencies: ["BluetoothControl"],
            path: "Tests/BluetoothControlTests"
        )
    ]
)
