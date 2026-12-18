// swift-tools-version: 5.9
import Foundation
import PackageDescription

// Absolute path so both `swift run` and Xcode's linker find the plist.
// A relative path fails when Xcode invokes ld outside the package root.
let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let infoPlist = packageRoot + "/Sources/ScreenDraw/Info.plist"

// Work around Command Line Tools SwiftPM omitting `-rpath` for Testing.framework
// and lib_TestingInterop.dylib when CLT (not Xcode.app) is the active developer directory.
// (On CLT-only machines, invoke:
//  swift test -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks)
let cltFrameworks = "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
let cltDeveloperUsrLib = "/Library/Developer/CommandLineTools/Library/Developer/usr/lib"
let activeDeveloperDir: String = {
    if let envDir = ProcessInfo.processInfo.environment["DEVELOPER_DIR"], !envDir.isEmpty {
        return envDir
    }
    if let link = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link") {
        return link
    }
    return "/Library/Developer/CommandLineTools"
}()
let needsCLTTestingRpath =
    activeDeveloperDir.hasPrefix("/Library/Developer/CommandLineTools")
    && FileManager.default.fileExists(atPath: cltFrameworks + "/Testing.framework")

let testLinkerSettings: [LinkerSetting] = needsCLTTestingRpath
    ? [.unsafeFlags([
        "-F", cltFrameworks,
        "-Xlinker", "-rpath", "-Xlinker", cltFrameworks,
        "-Xlinker", "-rpath", "-Xlinker", cltDeveloperUsrLib,
    ])]
    : []

let package = Package(
    name: "ScreenDraw",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "InkCore", targets: ["InkCore"]),
        .executable(name: "ScreenDraw", targets: ["ScreenDraw"]),
        .executable(name: "screen-draw", targets: ["screen-draw"]),
    ],
    targets: [
        .target(
            name: "InkCore"
        ),
        .executableTarget(
            name: "ScreenDraw",
            dependencies: ["InkCore"],
            exclude: ["Info.plist"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", infoPlist
                ])
            ]
        ),
        .executableTarget(
            name: "screen-draw",
            dependencies: ["InkCore"]
        ),
        .testTarget(
            name: "InkCoreTests",
            dependencies: ["InkCore"],
            linkerSettings: testLinkerSettings
        ),
    ]
)
