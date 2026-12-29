// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LastOpened",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "LastOpened", targets: ["LastOpened"])
    ],
    targets: [
        .executableTarget(
            name: "LastOpened",
            path: "LastOpened",
            resources: [.copy("FeltIcons")]
        )
    ]
)
