import Darwin
import Foundation

public enum InkSocketError: Error, LocalizedError, Equatable {
    case emptyPath
    case pathTooLong(path: String, length: Int, limit: Int)
    case directoryCreationFailed(path: String, detail: String)
    case socketCreationFailed(errno: Int32)
    case bindFailed(path: String, errno: Int32)
    case listenFailed(errno: Int32)
    case connectFailed(path: String, errno: Int32)
    case ioFailed(errno: Int32)
    case payloadTooLarge(limit: Int)
    case invalidResponse(String)
    case alreadyInUse(path: String)

    public var errorDescription: String? {
        switch self {
        case .emptyPath:
            return "IPC socket path cannot be empty."
        case .pathTooLong(let path, let length, let limit):
            return "IPC socket path '\(path)' is \(length) bytes, exceeding macOS sun_path limit (< \(limit) bytes)."
        case .directoryCreationFailed(let path, let detail):
            return "Failed to prepare IPC directory '\(path)': \(detail)"
        case .socketCreationFailed(let err):
            return "Failed to create Unix socket: \(String(cString: strerror(err)))"
        case .bindFailed(let path, let err):
            return "Failed to bind Unix socket at '\(path)': \(String(cString: strerror(err)))"
        case .listenFailed(let err):
            return "Failed to listen on Unix socket: \(String(cString: strerror(err)))"
        case .connectFailed(let path, let err):
            return "Could not connect to ScreenDraw at '\(path)': \(String(cString: strerror(err)))"
        case .ioFailed(let err):
            return "Unix socket I/O error: \(String(cString: strerror(err)))"
        case .payloadTooLarge(let limit):
            return "IPC payload exceeded maximum size of \(limit) bytes."
        case .invalidResponse(let detail):
            return "Invalid IPC response: \(detail)"
        case .alreadyInUse(let path):
            return "Another live ScreenDraw instance is already listening at '\(path)'."
        }
    }
}

public enum InkSocketPaths {
    // macOS sockaddr_un.sun_path is a 104-byte fixed C char array requiring a NUL terminator.
    public static let sunPathLimit = MemoryLayout.size(ofValue: sockaddr_un().sun_path)

    public static var defaultSocketPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return (home as NSString)
            .appendingPathComponent("Library/Caches/ScreenDraw/ipc.sock")
    }

    public static func validatePath(_ path: String) throws {
        guard !path.isEmpty else {
            throw InkSocketError.emptyPath
        }
        let byteCount = path.utf8.count
        guard byteCount < sunPathLimit else {
            throw InkSocketError.pathTooLong(path: path, length: byteCount, limit: sunPathLimit)
        }
    }

    public static func makeSockAddr(_ path: String) throws -> sockaddr_un {
        try validatePath(path)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: sunPathLimit) { dest in
                dest.initialize(repeating: 0, count: sunPathLimit)
                for i in 0..<bytes.count {
                    dest[i] = bytes[i]
                }
            }
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    public static func prepareParentDirectory(for socketPath: String) throws {
        let dirPath = (socketPath as NSString).deletingLastPathComponent
        guard !dirPath.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(
                atPath: dirPath,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw InkSocketError.directoryCreationFailed(
                path: dirPath,
                detail: error.localizedDescription
            )
        }
        if chmod(dirPath, 0o700) != 0 {
            throw InkSocketError.directoryCreationFailed(
                path: dirPath,
                detail: String(cString: strerror(errno))
            )
        }
    }
}

public final class InkSocketServer {
    public typealias RequestHandler = (InkIPCRequest) -> InkIPCResponse

    public static let maxPayloadBytes = 16 * 1024 * 1024

    public let socketPath: String
    private let handler: RequestHandler
    private let queue = DispatchQueue(label: "th.jtek.screendraw.ipc.server")
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var ownsSocketFile = false

    public init(socketPath: String = InkSocketPaths.defaultSocketPath, handler: @escaping RequestHandler) {
        self.socketPath = socketPath
        self.handler = handler
    }

    deinit {
        stop()
    }

    public func start() throws {
        guard listenFD < 0 else { return }
        try InkSocketPaths.validatePath(socketPath)
        try InkSocketPaths.prepareParentDirectory(for: socketPath)
        try cleanupStaleSocketIfNeeded()

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw InkSocketError.socketCreationFailed(errno: errno)
        }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = try InkSocketPaths.makeSockAddr(socketPath)
        let bindResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let err = errno
            Darwin.close(fd)
            throw InkSocketError.bindFailed(path: socketPath, errno: err)
        }

        chmod(socketPath, 0o600)

        guard Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            unlink(socketPath)
            throw InkSocketError.listenFailed(errno: err)
        }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        listenFD = fd
        ownsSocketFile = true

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        acceptSource = source
        source.resume()
    }

    public func stop() {
        let shouldUnlink = ownsSocketFile
        ownsSocketFile = false

        if let source = acceptSource {
            acceptSource = nil
            listenFD = -1
            source.cancel()
        } else if listenFD >= 0 {
            Darwin.close(listenFD)
            listenFD = -1
        }

        if shouldUnlink {
            unlink(socketPath)
        }
    }

    private func cleanupStaleSocketIfNeeded() throws {
        var st = stat()
        guard lstat(socketPath, &st) == 0 else { return }

        if (st.st_mode & S_IFMT) == S_IFSOCK {
            if isSocketActivelyListening(socketPath) {
                throw InkSocketError.alreadyInUse(path: socketPath)
            }
        }
        unlink(socketPath)
    }

    private func isSocketActivelyListening(_ path: String) -> Bool {
        let probe = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { return false }
        defer { Darwin.close(probe) }

        let flags = fcntl(probe, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(probe, F_SETFL, flags | O_NONBLOCK)
        }

        guard var addr = try? InkSocketPaths.makeSockAddr(path) else { return false }
        let res = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(probe, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return res == 0
    }

    private func acceptPendingConnections() {
        guard listenFD >= 0 else { return }
        while true {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR {
                    break
                }
                break
            }
            handleClient(clientFD)
        }
    }

    private func handleClient(_ fd: Int32) {
        defer { Darwin.close(fd) }
        // BSD/macOS accept() inherits O_NONBLOCK from the listening socket; restore blocking I/O with timeouts.
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0, (flags & O_NONBLOCK) != 0 {
            _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
        }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        setSocketTimeouts(fd: fd, seconds: 5)

        let response: InkIPCResponse
        do {
            let payload = try readAll(fd: fd, maxBytes: Self.maxPayloadBytes)
            let request = try JSONDecoder().decode(InkIPCRequest.self, from: payload)
            response = handler(request)
        } catch {
            response = InkIPCResponse(ok: false, error: error.localizedDescription)
        }

        if let encoded = try? JSONEncoder().encode(response) {
            var out = encoded
            out.append(0x0A)
            _ = try? writeAll(fd: fd, data: out)
        }
    }
}

public enum InkSocketClient {
    public static let maxResponseBytes = 1 * 1024 * 1024

    public static func send(
        _ request: InkIPCRequest,
        socketPath: String = InkSocketPaths.defaultSocketPath,
        timeout: TimeInterval = 5.0
    ) throws -> InkIPCResponse {
        var addr = try InkSocketPaths.makeSockAddr(socketPath)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw InkSocketError.socketCreationFailed(errno: errno)
        }
        defer { Darwin.close(fd) }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        setSocketTimeouts(fd: fd, seconds: timeout)

        let connected = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            throw InkSocketError.connectFailed(path: socketPath, errno: errno)
        }

        let payload = try JSONEncoder().encode(request)
        try writeAll(fd: fd, data: payload)
        Darwin.shutdown(fd, SHUT_WR)

        let responseData = try readAll(fd: fd, maxBytes: maxResponseBytes)
        guard !responseData.isEmpty else {
            throw InkSocketError.invalidResponse("Empty response from server")
        }
        do {
            return try JSONDecoder().decode(InkIPCResponse.self, from: responseData)
        } catch {
            throw InkSocketError.invalidResponse(error.localizedDescription)
        }
    }
}

private func setSocketTimeouts(fd: Int32, seconds: TimeInterval) {
    let clamped = max(0.1, seconds)
    let whole = Int(clamped)
    let micros = Int32((clamped - Double(whole)) * 1_000_000)
    var tv = timeval(tv_sec: whole, tv_usec: micros)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
}

private func writeAll(fd: Int32, data: Data) throws {
    try data.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress else { return }
        var offset = 0
        while offset < rawBuffer.count {
            let written = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
            if written < 0 {
                if errno == EINTR { continue }
                throw InkSocketError.ioFailed(errno: errno)
            }
            offset += written
        }
    }
}

private func readAll(fd: Int32, maxBytes: Int) throws -> Data {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
        let count = Darwin.read(fd, &buffer, buffer.count)
        if count < 0 {
            if errno == EINTR { continue }
            throw InkSocketError.ioFailed(errno: errno)
        }
        if count == 0 { break }
        if result.count + count > maxBytes {
            throw InkSocketError.payloadTooLarge(limit: maxBytes)
        }
        result.append(buffer, count: count)
    }
    return result
}
