// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MrBeanReminders",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "MrBeanReminders",
            path: "Sources/MrBeanReminders",
            resources: [.process("Resources")]
        )
    ]
)
