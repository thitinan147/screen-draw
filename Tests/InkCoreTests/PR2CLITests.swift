import AppKit
import CoreGraphics
import CoreText
import Darwin
import Foundation
import ImageIO
import Testing
@testable import InkCore

@Suite("PR2 CLI, IPC, Headless Annotate, and Vision OCR Tests")
struct PR2CLITests {

    private func makeTempDir(prefix: String = "sd") throws -> URL {
        // Keep path short so Unix socket paths stay well below macOS 104-byte sun_path limit.
        let dir = URL(fileURLWithPath: "/tmp/\(prefix)-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeSolidPNG(
        width: Int,
        height: Int,
        r: CGFloat = 1,
        g: CGFloat = 1,
        b: CGFloat = 1,
        a: CGFloat = 1
    ) throws -> CGImage {
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: a))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(ctx.makeImage())
    }

    private func makeOCRTestPNG(width: Int, height: Int, lines: [(text: String, topY: CGFloat)]) throws -> CGImage {
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateUIFontForLanguage(.system, 42, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, 42, nil)
        let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: black,
        ]
        ctx.textMatrix = .identity

        for entry in lines {
            let attrStr = CFAttributedStringCreate(nil, entry.text as CFString, attrs as CFDictionary)!
            let ctLine = CTLineCreateWithAttributedString(attrStr)
            let baselineY = CGFloat(height) - entry.topY - 42
            ctx.textPosition = CGPoint(x: 60, y: baselineY)
            CTLineDraw(ctLine, ctx)
        }
        return try #require(ctx.makeImage())
    }

    private func rgbaPixel(in image: CGImage, topLeftX x: Int, topLeftY y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = try #require(CGContext(
            data: &bytes,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let offset = (y * image.width + x) * 4
        return (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
    }

    @Test("IPC validates sun_path < 104 bytes, enforces 0700 dir, cleans stale socket, and round-trips show/clear")
    func ipcSocketRoundTripAndSecurity() throws {
        let exactLimitPath = "/" + String(repeating: "a", count: InkSocketPaths.sunPathLimit - 1)
        #expect(exactLimitPath.utf8.count == InkSocketPaths.sunPathLimit)
        #expect(throws: InkSocketError.pathTooLong(
            path: exactLimitPath,
            length: InkSocketPaths.sunPathLimit,
            limit: InkSocketPaths.sunPathLimit
        )) {
            try InkSocketPaths.validatePath(exactLimitPath)
        }
        try InkSocketPaths.validatePath(InkSocketPaths.defaultSocketPath)

        let baseDir = try makeTempDir(prefix: "sdipc")
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let socketDir = baseDir.appendingPathComponent("sockdir")
        let socketPath = socketDir.appendingPathComponent("ipc.sock").path

        try FileManager.default.createDirectory(
            at: socketDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755]
        )
        let staleFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(staleFD >= 0)
        var staleAddr = try InkSocketPaths.makeSockAddr(socketPath)
        let staleBind = withUnsafePointer(to: &staleAddr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(staleFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(staleBind == 0)
        Darwin.close(staleFD)
        #expect(FileManager.default.fileExists(atPath: socketPath))

        let board = InkBoard()
        let display = DisplayDescriptor(
            id: 42,
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            backingScaleFactor: 2.0,
            isMain: true
        )

        let server = InkSocketServer(socketPath: socketPath) { request in
            switch request {
            case .show(let payload):
                if payload.replace {
                    if let group = payload.group {
                        board.removeGroup(group)
                    } else {
                        board.removeAll()
                    }
                }
                for spec in payload.marks {
                    if let mark = try? spec.toInkMark(
                        display: display,
                        units: payload.units,
                        group: payload.group,
                        expiresAt: payload.duration.map { Date().addingTimeInterval($0) },
                        fadeDuration: InkFade.fadeDuration,
                        nextBadgeNumber: { board.nextBadgeNumber() }
                    ) {
                        board.add(mark, on: display.id)
                    }
                }
                return InkIPCResponse(ok: true, count: payload.marks.count)
            case .clear(let payload):
                if let group = payload.group {
                    let removed = board.removeGroup(group)
                    let count = removed.values.reduce(0) { $0 + $1.count }
                    return InkIPCResponse(ok: true, count: count)
                }
                board.removeAll()
                return InkIPCResponse(ok: true)
            }
        }

        try server.start()

        var dirStat = stat()
        #expect(stat(socketDir.path, &dirStat) == 0)
        #expect((dirStat.st_mode & 0o777) == 0o700)

        let showResp = try InkSocketClient.send(
            .show(InkShowPayload(
                marks: [
                    InkMarkSpec(type: .rect, color: "red", x: 100, y: 200, width: 300, height: 100),
                    InkMarkSpec(type: .badge, color: "blue", x: 50, y: 50),
                ],
                replace: false,
                group: "demo",
                display: .main,
                units: .pt,
                duration: 10
            )),
            socketPath: socketPath
        )
        #expect(showResp.ok)
        #expect(showResp.count == 2)
        #expect(board.marks(on: display.id).count == 2)

        let showOther = try InkSocketClient.send(
            .show(InkShowPayload(
                marks: [InkMarkSpec(type: .redact, color: "black", x: 10, y: 10, width: 80, height: 20)],
                group: "keep"
            )),
            socketPath: socketPath
        )
        #expect(showOther.ok)
        #expect(board.marks(on: display.id).count == 3)

        let clearGroup = try InkSocketClient.send(.clear(InkClearPayload(group: "demo")), socketPath: socketPath)
        #expect(clearGroup.ok)
        #expect(clearGroup.count == 2)
        #expect(board.marks(on: display.id).count == 1)
        #expect(board.marks(on: display.id).first?.group == "keep")

        let clearAll = try InkSocketClient.send(.clear(InkClearPayload()), socketPath: socketPath)
        #expect(clearAll.ok)
        #expect(board.marks(on: display.id).isEmpty)

        server.stop()
        #expect(!FileManager.default.fileExists(atPath: socketPath))
    }

    @Test("pt and px coordinates convert accurately with Retina 2x backingScaleFactor")
    func ptAndPxRetinaCoordinateConversion() {
        let retina = DisplayDescriptor(
            id: 1,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            backingScaleFactor: 2.0,
            isMain: true
        )

        let ptPoint = InkCoordinates.toCanvasPoint(CGPoint(x: 100, y: 200), units: .pt, display: retina)
        #expect(abs(ptPoint.x - 100) < 0.001)
        #expect(abs(ptPoint.y - 782) < 0.001)

        let pxPoint = InkCoordinates.toCanvasPoint(CGPoint(x: 200, y: 400), units: .px, display: retina)
        #expect(abs(pxPoint.x - 100) < 0.001)
        #expect(abs(pxPoint.y - 782) < 0.001)

        let pxRect = InkCoordinates.toCanvasRect(
            CGRect(x: 400, y: 200, width: 600, height: 100),
            units: .px,
            display: retina
        )
        #expect(abs(pxRect.origin.x - 200) < 0.001)
        #expect(abs(pxRect.origin.y - 832) < 0.001)
        #expect(abs(pxRect.size.width - 300) < 0.001)
        #expect(abs(pxRect.size.height - 50) < 0.001)
    }

    @Test("Multi-monitor selector resolves main, active, index, and maps into target display scale")
    func multiMonitorCoordinateMapping() throws {
        let primary = DisplayDescriptor(
            id: 10,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            backingScaleFactor: 2.0,
            isMain: true
        )
        let external1x = DisplayDescriptor(
            id: 20,
            frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            backingScaleFactor: 1.0,
            isMain: false
        )
        let displays = [primary, external1x]

        #expect(try InkCoordinates.resolveDisplay(selector: .main, displays: displays, activeDisplayID: 20).id == 10)
        #expect(try InkCoordinates.resolveDisplay(selector: .active, displays: displays, activeDisplayID: 20).id == 20)
        #expect(try InkCoordinates.resolveDisplay(selector: .index(1), displays: displays).id == 20)
        #expect(throws: DisplayResolutionError.indexOutOfRange(index: 5, count: 2)) {
            _ = try InkCoordinates.resolveDisplay(selector: .index(5), displays: displays)
        }

        let spec = InkMarkSpec(type: .rect, color: "green", x: 100, y: 80, width: 200, height: 100)
        let mark = try spec.toInkMark(
            display: external1x,
            units: .px,
            group: "m2",
            expiresAt: nil,
            fadeDuration: InkFade.fadeDuration,
            nextBadgeNumber: { 1 }
        )
        if case .box(let rect) = mark.shape {
            #expect(abs(rect.origin.x - 100) < 0.001)
            #expect(abs(rect.origin.y - (1080 - 80 - 100)) < 0.001)
            #expect(abs(rect.width - 200) < 0.001)
            #expect(abs(rect.height - 100) < 0.001)
        } else {
            Issue.record("Expected .box shape")
        }
    }

    @Test("Headless annotate renders all 7 mark types onto new PNG and refuses to overwrite input")
    func headlessAnnotateRendersMarksAndRefusesOverwrite() throws {
        let dir = try makeTempDir(prefix: "sdann")
        defer { try? FileManager.default.removeItem(at: dir) }

        let inputURL = dir.appendingPathComponent("input.png")
        let outputURL = dir.appendingPathComponent("output.png")
        let baseImage = try makeSolidPNG(width: 600, height: 400, r: 1, g: 1, b: 1, a: 1)
        try InkHeadlessRenderer.writePNG(baseImage, to: inputURL)
        let originalInputData = try Data(contentsOf: inputURL)

        let json = """
        [
          { "type": "freehand", "color": "red", "size": 3, "points": [[20, 20], [80, 40], [140, 20]] },
          { "type": "arrow", "color": "blue", "size": 2, "from": [30, 80], "to": [180, 80] },
          { "type": "rect", "color": "green", "size": 2, "x": 220, "y": 30, "width": 140, "height": 80 },
          { "type": "highlighter", "color": "yellow", "size": 3, "points": [[40, 160], [260, 160]] },
          { "type": "redact", "color": "black", "x": 320, "y": 140, "width": 180, "height": 50 },
          { "type": "badge", "color": "red", "size": 3, "number": 1, "x": 520, "y": 70 },
          { "type": "text", "color": "white", "size": 2, "x": 40, "y": 240, "text": "ทดสอบปี้ที่ผู้ Hello" }
        ]
        """
        let batch = try InkBatchDocument.decode(from: Data(json.utf8))
        #expect(batch.marks.count == 7)

        #expect(throws: InkHeadlessError.outputOverwritesInput(inputURL.path)) {
            try InkHeadlessRenderer.annotate(inputURL: inputURL, outputURL: inputURL, specs: batch.marks)
        }

        let symlinkURL = dir.appendingPathComponent("alias.png")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: inputURL)
        #expect(throws: InkHeadlessError.outputOverwritesInput(inputURL.path)) {
            try InkHeadlessRenderer.annotate(inputURL: inputURL, outputURL: symlinkURL, specs: batch.marks)
        }

        try InkHeadlessRenderer.annotate(inputURL: inputURL, outputURL: outputURL, specs: batch.marks)
        #expect(FileManager.default.fileExists(atPath: outputURL.path))

        #expect(try Data(contentsOf: inputURL) == originalInputData)

        let rendered = try InkHeadlessRenderer.loadCGImage(from: outputURL)
        #expect(rendered.width == 600)
        #expect(rendered.height == 400)

        let redactPx = try rgbaPixel(in: rendered, topLeftX: 400, topLeftY: 165)
        #expect(redactPx.r == 0 && redactPx.g == 0 && redactPx.b == 0 && redactPx.a == 255)

        let hlPx = try rgbaPixel(in: rendered, topLeftX: 150, topLeftY: 160)
        #expect(hlPx.r > 240)
        #expect(hlPx.g > 210 && hlPx.g < 252)
        #expect(hlPx.b > 130 && hlPx.b < 200)

        let rectPx = try rgbaPixel(in: rendered, topLeftX: 290, topLeftY: 30)
        #expect(!(rectPx.r > 245 && rectPx.g > 245 && rectPx.b > 245))

        let arrowPx = try rgbaPixel(in: rendered, topLeftX: 100, topLeftY: 80)
        #expect(arrowPx.b > 180 && arrowPx.r < 80)

        let badgePx = try rgbaPixel(in: rendered, topLeftX: 510, topLeftY: 60)
        #expect(badgePx.r > 200 && badgePx.g < 100)

        let pillPx = try rgbaPixel(in: rendered, topLeftX: 46, topLeftY: 246)
        #expect(pillPx.r < 110 && pillPx.g < 110 && pillPx.b < 110)

        let bgPx = try rgbaPixel(in: rendered, topLeftX: 580, topLeftY: 380)
        #expect(bgPx.r == 255 && bgPx.g == 255 && bgPx.b == 255)
    }

    @Test("Vision OCR finds English and Thai text with top-left pixel bboxes and supports --nth")
    func visionOCRFindsEnglishAndThaiText() throws {
        let dir = try makeTempDir(prefix: "sdocr")
        defer { try? FileManager.default.removeItem(at: dir) }

        let imageURL = dir.appendingPathComponent("ocr-sample.png")
        let img = try makeOCRTestPNG(
            width: 900,
            height: 420,
            lines: [
                ("Submit Button Alpha", topY: 50),
                ("ตั้งค่าหน้าจอ ภาษาไทย", topY: 160),
                ("Submit Button Beta", topY: 280),
            ]
        )
        try InkHeadlessRenderer.writePNG(img, to: imageURL)

        let enResult = try InkVisionOCR.find(in: imageURL, query: "Submit")
        #expect(enResult.imageWidth == 900)
        #expect(enResult.imageHeight == 420)
        #expect(enResult.matches.count >= 2)

        let first = enResult.matches[0]
        let second = enResult.matches[1]
        #expect(first.bbox.y < 140)
        #expect(second.bbox.y > 220)
        #expect(first.bbox.width > 40 && first.bbox.height > 15)
        #expect(first.confidence > 0.3)

        let nth2 = try InkVisionOCR.find(in: imageURL, query: "Submit", nth: 2)
        #expect(nth2.matches.count == 1)
        #expect(nth2.matches[0] == second)

        let thaiResult = try InkVisionOCR.find(in: imageURL, query: "ภาษาไทย")
        #expect(!thaiResult.matches.isEmpty)
        let thaiMatch = try #require(thaiResult.matches.first)
        #expect(thaiMatch.bbox.y > 120 && thaiMatch.bbox.y < 260)
        #expect(thaiMatch.bbox.width > 40 && thaiMatch.bbox.height > 15)
    }

    @Test("screen-draw CLI binary runs show, clear, annotate, find --json, and rejects overwrite and unknown commands")
    func cliBinaryEndToEndIntegration() throws {
        let cliURL = try locateCLIBinary()
        let dir = try makeTempDir(prefix: "sdcli")
        defer { try? FileManager.default.removeItem(at: dir) }

        let help = try runCLI(cliURL, args: ["--help"])
        #expect(help.status == 0)
        #expect(help.stdout.contains("⌃⌥B"))
        #expect(help.stdout.contains("⌘Z"))
        #expect(help.stdout.contains("Esc"))
        #expect(help.stdout.contains("Accessibility"))
        #expect(!help.stdout.lowercased().contains("doctor"))

        let doctor = try runCLI(cliURL, args: ["doctor"])
        #expect(doctor.status != 0)

        let socketPath = dir.appendingPathComponent("cli.sock").path
        var receivedShow: InkShowPayload?
        var receivedClear: InkClearPayload?
        let server = InkSocketServer(socketPath: socketPath) { req in
            switch req {
            case .show(let payload):
                receivedShow = payload
                return InkIPCResponse(ok: true, count: payload.marks.count)
            case .clear(let payload):
                receivedClear = payload
                return InkIPCResponse(ok: true, count: 100)
            }
        }
        try server.start()
        defer { server.stop() }

        var manyMarks: [InkMarkSpec] = []
        for idx in 0..<99 {
            manyMarks.append(InkMarkSpec(
                type: .rect,
                color: "red",
                x: Double(idx * 5),
                y: Double(idx * 3),
                width: 40,
                height: 20
            ))
        }
        let longThaiLabel = "ทดสอบข้อความยาวมาก ปี้ที่ผู้ ScreenDraw CLI Overlay 0123456789 " + String(repeating: "กขคงจ", count: 8)
        manyMarks.append(InkMarkSpec(type: .text, color: "yellow", x: 20, y: 20, text: longThaiLabel))
        let batchData = try JSONEncoder().encode(manyMarks)

        let showRes = try runCLI(
            cliURL,
            args: ["show", "--socket", socketPath, "--replace", "--group", "batch1", "--display", "active", "--units", "px", "--duration", "4.5"],
            stdinData: batchData
        )
        #expect(showRes.status == 0, "stderr: \(showRes.stderr)")
        #expect(receivedShow?.marks.count == 100)
        #expect(receivedShow?.replace == true)
        #expect(receivedShow?.group == "batch1")
        #expect(receivedShow?.display == .active)
        #expect(receivedShow?.units == .px)
        #expect(receivedShow?.duration == 4.5)

        let clearRes = try runCLI(cliURL, args: ["clear", "--socket", socketPath, "--group", "batch1"])
        #expect(clearRes.status == 0, "stderr: \(clearRes.stderr)")
        #expect(receivedClear?.group == "batch1")

        let inputPNG = dir.appendingPathComponent("in.png")
        let outputPNG = dir.appendingPathComponent("out.png")
        let ocrImg = try makeOCRTestPNG(
            width: 800,
            height: 360,
            lines: [
                ("Deploy Release", topY: 40),
                ("ยืนยันการทำงาน", topY: 140),
                ("Deploy Release", topY: 240),
            ]
        )
        try InkHeadlessRenderer.writePNG(ocrImg, to: inputPNG)

        let overwriteRes = try runCLI(
            cliURL,
            args: ["annotate", inputPNG.path, "-o", inputPNG.path],
            stdinData: Data("[{\"type\":\"redact\",\"x\":10,\"y\":10,\"width\":40,\"height\":20}]".utf8)
        )
        #expect(overwriteRes.status != 0)

        let annotateRes = try runCLI(
            cliURL,
            args: ["annotate", inputPNG.path, "-o", outputPNG.path],
            stdinData: batchData
        )
        #expect(annotateRes.status == 0, "stderr: \(annotateRes.stderr)")
        #expect(FileManager.default.fileExists(atPath: outputPNG.path))

        let findRes = try runCLI(cliURL, args: ["find", inputPNG.path, "Deploy", "--json", "--nth", "2"])
        #expect(findRes.status == 0, "stderr: \(findRes.stderr)")
        let decoded = try JSONDecoder().decode(OCRFindResult.self, from: Data(findRes.stdout.utf8))
        #expect(decoded.imageWidth == 800)
        #expect(decoded.imageHeight == 360)
        #expect(decoded.matches.count == 1)
        #expect(decoded.matches[0].bbox.y > 180)
    }

    private func locateCLIBinary() throws -> URL {
        let testBundleDir = Bundle.main.bundleURL.deletingLastPathComponent()
        let directSibling = testBundleDir.appendingPathComponent("screen-draw")
        if FileManager.default.isExecutableFile(atPath: directSibling.path) {
            return directSibling
        }
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for candidate in [
            repoRoot.appendingPathComponent(".build/debug/screen-draw"),
            repoRoot.appendingPathComponent(".build/arm64-apple-macosx/debug/screen-draw"),
            repoRoot.appendingPathComponent(".build/x86_64-apple-macosx/debug/screen-draw"),
        ] {
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        throw InkHeadlessError.inputNotFound("screen-draw binary not found in .build")
    }

    private func runCLI(
        _ executable: URL,
        args: [String],
        stdinData: Data? = nil
    ) throws -> (status: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        if let stdinData {
            let inPipe = Pipe()
            proc.standardInput = inPipe
            try proc.run()
            inPipe.fileHandleForWriting.write(stdinData)
            try inPipe.fileHandleForWriting.close()
        } else {
            proc.standardInput = FileHandle.nullDevice
            try proc.run()
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (
            proc.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }
}
