// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "CompressPDF",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "CompressPDFCore"),
        .executableTarget(
            name: "CompressPDF",
            dependencies: ["CompressPDFCore"]
        ),
        .testTarget(
            name: "CompressPDFTests",
            dependencies: ["CompressPDFCore"]
        ),
    ]
)
