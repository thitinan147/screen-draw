// swift-tools-version: 5.9
import Foundation
import PackageDescription

// Absolute path so both `swift run` and Xcode's linker find the plist.
// A relative path fails when Xcode invokes ld outside the package root.
let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let infoPlist = packageRoot + "/Sources/ScreenDraw/Info.plist"

let package = Package(
    name: "ScreenDraw",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ScreenDraw", targets: ["ScreenDraw"])
    ],
    targets: [
        .executableTarget(
            name: "ScreenDraw",
            exclude: ["Info.plist"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", infoPlist
                ])
            ]
        )
    ]
)
