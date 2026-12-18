import Darwin
import Foundation
import InkCore

private enum CLIError: Error, LocalizedError {
    case usage(String)
    case runtime(String)

    var errorDescription: String? {
        switch self {
        case .usage(let msg), .runtime(let msg):
            return msg
        }
    }

    var exitCode: Int32 {
        switch self {
        case .usage: return 2
        case .runtime: return 1
        }
    }
}

private enum ScreenDrawCLI {
    static let version = "0.2.0"

    static func run(_ args: [String]) -> Int32 {
        guard let first = args.first else {
            printMainHelp()
            return 2
        }

        do {
            switch first {
            case "-h", "--help":
                printMainHelp()
                return 0
            case "--version", "-v":
                print("screen-draw \(version)")
                return 0
            case "help":
                printHelp(for: args.dropFirst().first)
                return 0
            case "show":
                try runShow(Array(args.dropFirst()))
                return 0
            case "clear":
                try runClear(Array(args.dropFirst()))
                return 0
            case "annotate":
                try runAnnotate(Array(args.dropFirst()))
                return 0
            case "find":
                try runFind(Array(args.dropFirst()))
                return 0
            default:
                throw CLIError.usage("Unknown command '\(first)'. Run 'screen-draw --help' for usage.")
            }
        } catch let error as CLIError {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            return error.exitCode
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func runShow(_ args: [String]) throws {
        var replaceFlag = false
        var groupFlag: String?
        var displayFlag: DisplaySelector?
        var unitsFlag: CoordinateUnits?
        var durationFlag: TimeInterval?
        var launchFlag = false
        var socketPath = defaultSocketPath()
        var positionals: [String] = []

        var i = 0
        var stopOptions = false
        while i < args.count {
            let arg = args[i]
            if !stopOptions {
                if arg == "--" {
                    stopOptions = true
                    i += 1
                    continue
                }
                if arg == "-h" || arg == "--help" {
                    printShowHelp()
                    return
                }
                if arg == "--replace" {
                    replaceFlag = true
                    i += 1
                    continue
                }
                if arg == "--launch" {
                    launchFlag = true
                    i += 1
                    continue
                }
                if let (opt, val, step) = try parseOptionValue(args, index: i, names: ["--group"]) {
                    guard !val.isEmpty else { throw CLIError.usage("\(opt) cannot be empty.") }
                    groupFlag = val
                    i += step
                    continue
                }
                if let (opt, val, step) = try parseOptionValue(args, index: i, names: ["--display"]) {
                    guard let parsed = DisplaySelector(argument: val) else {
                        throw CLIError.usage(
                            "Invalid value '\(val)' for \(opt). Expected main, active, or a display index (0, 1, ...)."
                        )
                    }
                    displayFlag = parsed
                    i += step
                    continue
                }
                if let (opt, val, step) = try parseOptionValue(args, index: i, names: ["--units"]) {
                    guard let parsed = CoordinateUnits(rawValue: val.lowercased()) else {
                        throw CLIError.usage("Invalid value '\(val)' for \(opt). Expected pt or px.")
                    }
                    unitsFlag = parsed
                    i += step
                    continue
                }
                if let (opt, val, step) = try parseOptionValue(args, index: i, names: ["--duration"]) {
                    guard let seconds = Double(val), seconds.isFinite, seconds > 0 else {
                        throw CLIError.usage("Invalid value '\(val)' for \(opt). Expected positive seconds.")
                    }
                    durationFlag = seconds
                    i += step
                    continue
                }
                if let (_, val, step) = try parseOptionValue(args, index: i, names: ["--socket"]) {
                    socketPath = val
                    i += step
                    continue
                }
                if arg.hasPrefix("-"), arg != "-" {
                    throw CLIError.usage("Unknown option '\(arg)' for 'show'. Run 'screen-draw show --help'.")
                }
            }
            positionals.append(arg)
            i += 1
        }

        if positionals.count > 1 {
            throw CLIError.usage("Too many positional arguments for 'show'. Expected at most one JSON file path.")
        }

        let inputData = try readJSONInput(filePath: positionals.first)
        let batch = try decodeBatch(from: inputData)
        for spec in batch.marks {
            try spec.validate()
        }

        let payload = InkShowPayload(
            marks: batch.marks,
            replace: replaceFlag || (batch.replace ?? false),
            group: groupFlag ?? batch.group,
            display: displayFlag ?? batch.display ?? .main,
            units: unitsFlag ?? batch.units ?? .pt,
            duration: durationFlag ?? batch.duration
        )

        let response = try sendIPC(.show(payload), socketPath: socketPath, launchIfNeeded: launchFlag)
        guard response.ok else {
            throw CLIError.runtime(response.error ?? "ScreenDraw rejected the request.")
        }
    }

    private static func runClear(_ args: [String]) throws {
        var groupFlag: String?
        var socketPath = defaultSocketPath()

        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "-h" || arg == "--help" {
                printClearHelp()
                return
            }
            if let (opt, val, step) = try parseOptionValue(args, index: i, names: ["--group"]) {
                guard !val.isEmpty else { throw CLIError.usage("\(opt) cannot be empty.") }
                groupFlag = val
                i += step
                continue
            }
            if let (_, val, step) = try parseOptionValue(args, index: i, names: ["--socket"]) {
                socketPath = val
                i += step
                continue
            }
            throw CLIError.usage("Unknown argument '\(arg)' for 'clear'. Run 'screen-draw clear --help'.")
        }

        let response = try sendIPC(
            .clear(InkClearPayload(group: groupFlag)),
            socketPath: socketPath,
            launchIfNeeded: false
        )
        guard response.ok else {
            throw CLIError.runtime(response.error ?? "ScreenDraw failed to clear marks.")
        }
    }

    private static func runAnnotate(_ args: [String]) throws {
        var outputPath: String?
        var marksPath: String?
        var units: CoordinateUnits = .px
        var scale: Double = 1.0
        var positionals: [String] = []

        var i = 0
        var stopOptions = false
        while i < args.count {
            let arg = args[i]
            if !stopOptions {
                if arg == "--" {
                    stopOptions = true
                    i += 1
                    continue
                }
                if arg == "-h" || arg == "--help" {
                    printAnnotateHelp()
                    return
                }
                if let (_, val, step) = try parseOptionValue(args, index: i, names: ["-o", "--output"]) {
                    outputPath = val
                    i += step
                    continue
                }
                if let (_, val, step) = try parseOptionValue(args, index: i, names: ["-m", "--marks"]) {
                    marksPath = val
                    i += step
                    continue
                }
                if let (opt, val, step) = try parseOptionValue(args, index: i, names: ["--units"]) {
                    guard let parsed = CoordinateUnits(rawValue: val.lowercased()) else {
                        throw CLIError.usage("Invalid value '\(val)' for \(opt). Expected px or pt.")
                    }
                    units = parsed
                    i += step
                    continue
                }
                if let (opt, val, step) = try parseOptionValue(args, index: i, names: ["--scale"]) {
                    guard let parsed = Double(val), parsed.isFinite, parsed > 0 else {
                        throw CLIError.usage("Invalid value '\(val)' for \(opt). Expected positive number.")
                    }
                    scale = parsed
                    i += step
                    continue
                }
                if arg.hasPrefix("-"), arg != "-" {
                    throw CLIError.usage("Unknown option '\(arg)' for 'annotate'. Run 'screen-draw annotate --help'.")
                }
            }
            positionals.append(arg)
            i += 1
        }

        guard let inputPath = positionals.first else {
            throw CLIError.usage("Missing <input.png>. Usage: screen-draw annotate <input.png> -o <output.png> [marks.json]")
        }
        guard let outputPath, !outputPath.isEmpty else {
            throw CLIError.usage("Missing required -o <output.png> option (in-place overwrite is not allowed).")
        }
        if positionals.count > 2 {
            throw CLIError.usage("Too many positional arguments for 'annotate'.")
        }
        if marksPath != nil, positionals.count == 2 {
            throw CLIError.usage("Specify marks JSON either with --marks or as a positional argument, not both.")
        }

        let resolvedMarksPath = marksPath ?? (positionals.count == 2 ? positionals[1] : nil)
        let jsonData = try readJSONInput(filePath: resolvedMarksPath)
        let batch = try decodeBatch(from: jsonData)

        let inputURL = URL(fileURLWithPath: inputPath)
        let outputURL = URL(fileURLWithPath: outputPath)
        try InkHeadlessRenderer.annotate(
            inputURL: inputURL,
            outputURL: outputURL,
            specs: batch.marks,
            units: units,
            scale: CGFloat(scale)
        )
    }

    private static func runFind(_ args: [String]) throws {
        var outputJSON = false
        var nth: Int?
        var positionals: [String] = []

        var i = 0
        var stopOptions = false
        while i < args.count {
            let arg = args[i]
            if !stopOptions {
                if arg == "--" {
                    stopOptions = true
                    i += 1
                    continue
                }
                if arg == "-h" || arg == "--help" {
                    printFindHelp()
                    return
                }
                if arg == "--json" {
                    outputJSON = true
                    i += 1
                    continue
                }
                if let (opt, val, step) = try parseOptionValue(args, index: i, names: ["--nth"]) {
                    guard let parsed = Int(val), parsed >= 1 else {
                        throw CLIError.usage("Invalid value '\(val)' for \(opt). Expected integer >= 1.")
                    }
                    nth = parsed
                    i += step
                    continue
                }
                if arg.hasPrefix("-") {
                    throw CLIError.usage("Unknown option '\(arg)' for 'find'. Run 'screen-draw find --help'.")
                }
            }
            positionals.append(arg)
            i += 1
        }

        guard positionals.count == 2 else {
            throw CLIError.usage("Usage: screen-draw find <file.png> \"<text>\" [--json] [--nth <n>]")
        }

        let imageURL = URL(fileURLWithPath: positionals[0])
        let query = positionals[1]
        let result = try InkVisionOCR.find(in: imageURL, query: query, nth: nth)

        if outputJSON {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(result)
            if let text = String(data: data, encoding: .utf8) {
                print(text)
            }
        } else if result.matches.isEmpty {
            print("No matches found for \"\(query)\" (\(result.imageWidth)x\(result.imageHeight))")
        } else {
            for (index, match) in result.matches.enumerated() {
                let b = match.bbox
                let conf = String(format: "%.2f", match.confidence)
                print(
                    "\(index + 1): \"\(match.text)\" x=\(b.x) y=\(b.y) width=\(b.width) height=\(b.height) confidence=\(conf)"
                )
            }
        }
    }

    private static func defaultSocketPath() -> String {
        if let env = ProcessInfo.processInfo.environment["SCREENDRAW_SOCKET"], !env.isEmpty {
            return env
        }
        return InkSocketPaths.defaultSocketPath
    }

    private static func parseOptionValue(
        _ args: [String],
        index: Int,
        names: [String]
    ) throws -> (option: String, value: String, step: Int)? {
        let arg = args[index]
        for name in names {
            if arg == name {
                guard index + 1 < args.count else {
                    throw CLIError.usage("Option '\(name)' requires a value.")
                }
                return (name, args[index + 1], 2)
            }
            let prefix = name + "="
            if arg.hasPrefix(prefix) {
                return (name, String(arg.dropFirst(prefix.count)), 1)
            }
        }
        return nil
    }

    private static func readJSONInput(filePath: String?) throws -> Data {
        let data: Data
        if let filePath, filePath != "-" {
            let url = URL(fileURLWithPath: filePath)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw CLIError.runtime("JSON file not found: \(filePath)")
            }
            data = try Data(contentsOf: url)
        } else {
            if isatty(STDIN_FILENO) != 0 {
                throw CLIError.usage("No JSON input provided. Pass a JSON file path or pipe JSON to stdin.")
            }
            data = FileHandle.standardInput.readDataToEndOfFile()
        }

        guard !data.isEmpty else {
            throw CLIError.usage("JSON input is empty.")
        }
        return data
    }

    private static func decodeBatch(from data: Data) throws -> InkBatchDocument {
        do {
            return try InkBatchDocument.decode(from: data)
        } catch {
            throw CLIError.usage("Invalid JSON marks batch: \(error.localizedDescription)")
        }
    }

    private static func sendIPC(
        _ request: InkIPCRequest,
        socketPath: String,
        launchIfNeeded: Bool
    ) throws -> InkIPCResponse {
        do {
            return try InkSocketClient.send(request, socketPath: socketPath)
        } catch let error as InkSocketError {
            guard case .connectFailed(_, let err) = error,
                  err == ENOENT || err == ECONNREFUSED
            else {
                throw error
            }
            guard launchIfNeeded else {
                throw CLIError.runtime(
                    "ScreenDraw.app is not running (cannot connect to '\(socketPath)'). Start ScreenDraw.app or pass --launch."
                )
            }
            try launchScreenDrawApp(socketPath: socketPath)
            return try waitForSocketAndSend(request, socketPath: socketPath, timeout: 5.0)
        }
    }

    private static func launchScreenDrawApp(socketPath: String) throws {
        let fm = FileManager.default
        let exeURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let exeDir = exeURL.deletingLastPathComponent()

        let macOSDir = exeDir
        let contentsDir = macOSDir.deletingLastPathComponent()
        let enclosingApp = contentsDir.deletingLastPathComponent()
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/ScreenDraw.app")

        let appCandidates = [
            enclosingApp.pathExtension == "app" ? enclosingApp : nil,
            exeDir.appendingPathComponent("ScreenDraw.app"),
            URL(fileURLWithPath: "/Applications/ScreenDraw.app"),
            homeApps,
        ].compactMap { $0 }

        let customSocket = socketPath != InkSocketPaths.defaultSocketPath
        if !customSocket {
            for bundle in appCandidates where fm.fileExists(atPath: bundle.path) {
                if runOpen(arguments: ["-g", "-a", bundle.path]) {
                    return
                }
            }
        }

        let siblingBinary = exeDir.appendingPathComponent("ScreenDraw")
        if fm.isExecutableFile(atPath: siblingBinary.path) {
            let proc = Process()
            proc.executableURL = siblingBinary
            var env = ProcessInfo.processInfo.environment
            if customSocket {
                env["SCREENDRAW_SOCKET"] = socketPath
            }
            proc.environment = env
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            return
        }

        if !customSocket, runOpen(arguments: ["-g", "-b", "th.jtek.screendraw"]) {
            return
        }

        throw CLIError.runtime(
            "Could not locate ScreenDraw.app to launch. Install ScreenDraw.app in /Applications or start it manually."
        )
    }

    private static func runOpen(arguments: [String]) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func waitForSocketAndSend(
        _ request: InkIPCRequest,
        socketPath: String,
        timeout: TimeInterval
    ) throws -> InkIPCResponse {
        let deadline = Date().addingTimeInterval(timeout)
        var lastError: Error?
        while Date() < deadline {
            do {
                return try InkSocketClient.send(request, socketPath: socketPath)
            } catch let error as InkSocketError {
                if case .connectFailed(_, let err) = error, err == ENOENT || err == ECONNREFUSED {
                    lastError = error
                    Thread.sleep(forTimeInterval: 0.1)
                    continue
                }
                throw error
            }
        }
        throw CLIError.runtime(
            "Timed out waiting for ScreenDraw.app IPC socket at '\(socketPath)': \(lastError?.localizedDescription ?? "unavailable")"
        )
    }

    private static func printHelp(for subcommand: String?) {
        switch subcommand {
        case "show": printShowHelp()
        case "clear": printClearHelp()
        case "annotate": printAnnotateHelp()
        case "find": printFindHelp()
        default: printMainHelp()
        }
    }

    private static func printMainHelp() {
        print("""
        screen-draw \(version) — CLI for live overlay drawing, headless PNG annotation, and Vision OCR

        USAGE:
          screen-draw <command> [options]

        COMMANDS:
          show [marks.json|-]                          Display JSON marks on the live ScreenDraw.app overlay
          clear [--group <name>]                       Clear all marks or a specific group on the live overlay
          annotate <input.png> -o <output.png> [json]  Headlessly render JSON marks onto a new PNG file
          find <file.png> "<text>" [--json] [--nth N]  Find text bounding boxes using Apple Vision OCR (Thai + English)

        OPTIONS:
          -h, --help      Show help (or 'screen-draw <command> --help')
          -v, --version   Show version

        PERMISSIONS & LIVE SHORTCUTS:
          ScreenDraw.app is 100% permission-free (no Screen Recording, no Accessibility).
          Local IPC uses Unix domain socket: ~/Library/Caches/ScreenDraw/ipc.sock
          In the live overlay, ⌘Z (undo) and Esc (exit & clear) work in draw mode (⌃⌥B)
          without requiring macOS Accessibility permission.
        """)
    }

    private static func printShowHelp() {
        print("""
        USAGE:
          screen-draw show [marks.json|-] [options]

        DESCRIPTION:
          Send a JSON batch of InkMark specs (from a file path or stdin) to ScreenDraw.app
          over the local Unix domain socket (~/Library/Caches/ScreenDraw/ipc.sock).
          Supported mark types: freehand, arrow, rect, text, highlighter, redact, badge.

        OPTIONS:
          --replace                    Replace existing marks (or only --group if combined)
          --group <name>               Tag marks with a group name
          --display <index|main|active> Target display (default: main)
          --units <pt|px>              Coordinate units (default: pt; px scales by backingScaleFactor)
          --duration <seconds>         Auto-expire marks after the given duration
          --launch                     Launch ScreenDraw.app and wait briefly for the IPC socket
          --socket <path>              Override IPC socket path (must be < 104 bytes)
          -h, --help                   Show this help

        NOTES:
          In the live overlay, ⌘Z (undo) and Esc (exit & clear) work in draw mode (⌃⌥B)
          without requiring macOS Accessibility permission.
        """)
    }

    private static func printClearHelp() {
        print("""
        USAGE:
          screen-draw clear [options]

        DESCRIPTION:
          Clear marks from the live ScreenDraw.app overlay via local Unix domain socket IPC.

        OPTIONS:
          --group <name>   Clear only marks belonging to <name> (omit to clear all marks)
          --socket <path>  Override IPC socket path (must be < 104 bytes)
          -h, --help       Show this help
        """)
    }

    private static func printAnnotateHelp() {
        print("""
        USAGE:
          screen-draw annotate <input.png> -o <output.png> [marks.json|-] [options]

        DESCRIPTION:
          Headlessly render a JSON batch of marks (freehand, arrow, rect, text with translucent
          pill, highlighter at alpha ~0.35, solid redact, numbered badge) onto <input.png> using
          CoreGraphics/CoreText without opening a GUI window. Always writes a new file at
          <output.png> and refuses to overwrite <input.png>.

        OPTIONS:
          -o, --output <output.png>  Required output PNG path (must differ from input)
          -m, --marks <marks.json>   Path to JSON marks file (defaults to positional arg or stdin)
          --units <px|pt>            Coordinate units (default: px)
          --scale <factor>           Pixel scale factor when using --units pt (default: 1.0)
          -h, --help                 Show this help
        """)
    }

    private static func printFindHelp() {
        print("""
        USAGE:
          screen-draw find <file.png> "<text>" [options]

        DESCRIPTION:
          Run Apple Vision OCR (VNRecognizeTextRequest with automaticallyDetectsLanguage = true,
          supporting Thai and English) and return word/substring bounding boxes in top-left
          pixel coordinates ({x, y, width, height}).

        OPTIONS:
          --json       Output structured JSON with imageWidth, imageHeight, and matches
          --nth <n>    Select only the N-th match (1-based reading order)
          -h, --help   Show this help
        """)
    }
}

exit(ScreenDrawCLI.run(Array(CommandLine.arguments.dropFirst())))
