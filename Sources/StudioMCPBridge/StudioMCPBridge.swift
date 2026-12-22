import Darwin
import Foundation

public struct StudioBridgeRequest: Codable, Sendable {
    public var id: UUID
    public var tool: String
    public var arguments: Data

    public init(id: UUID = UUID(), tool: String, arguments: Data) {
        self.id = id
        self.tool = tool
        self.arguments = arguments
    }
}

public struct StudioBridgeResponse: Codable, Sendable {
    public var id: UUID
    public var result: Data?
    public var error: String?

    public init(id: UUID, result: Data? = nil, error: String? = nil) {
        self.id = id
        self.result = result
        self.error = error
    }
}

public enum StudioBridgeError: Error, LocalizedError {
    case alreadyRunning
    case unavailable
    case invalidResponse
    case systemCall(String)

    public var errorDescription: String? {
        switch self {
        case .alreadyRunning:
            return "A Toon Studio control bridge is already running."
        case .unavailable:
            return "Toon Studio is not running. Start the app or use headless mode."
        case .invalidResponse:
            return "Toon Studio returned an invalid control response."
        case .systemCall(let detail):
            return detail
        }
    }
}

public enum StudioBridgePaths {
    public static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Toon Studio/MCP", isDirectory: true)
    }

    public static var socket: URL {
        directory.appendingPathComponent("studio.sock")
    }

    fileprivate static var lock: URL {
        directory.appendingPathComponent("studio.lock")
    }
}

public final class StudioBridgeServer: @unchecked Sendable {
    public typealias Handler = @Sendable (StudioBridgeRequest) async -> StudioBridgeResponse

    private let handler: Handler
    private let directoryURL: URL
    private let socketURL: URL
    private let lockURL: URL
    private let stateLock = NSLock()
    private var listener: Int32 = -1
    private var lockFile: Int32 = -1
    private var stopped = false

    public init(
        socketURL: URL = StudioBridgePaths.socket,
        handler: @escaping Handler
    ) {
        self.socketURL = socketURL
        directoryURL = socketURL.deletingLastPathComponent()
        lockURL = directoryURL.appendingPathComponent("studio.lock")
        self.handler = handler
    }

    public func start() throws {
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        guard chmod(directoryURL.path, 0o700) == 0 else {
            throw StudioBridgeError.systemCall("Could not secure the MCP bridge directory: \(systemError())")
        }

        lockFile = open(lockURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard lockFile >= 0 else {
            throw StudioBridgeError.systemCall("Could not open the MCP bridge lock: \(systemError())")
        }
        guard flock(lockFile, LOCK_EX | LOCK_NB) == 0 else {
            close(lockFile)
            lockFile = -1
            throw StudioBridgeError.alreadyRunning
        }

        do {
            listener = socket(AF_UNIX, SOCK_STREAM, 0)
            guard listener >= 0 else {
                throw StudioBridgeError.systemCall("Could not create the MCP bridge socket: \(systemError())")
            }

            var address = try unixAddress(path: socketURL.path)
            unlink(socketURL.path)
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(listener, $0, unixAddressLength(path: socketURL.path))
                }
            }
            guard bound == 0 else {
                throw StudioBridgeError.systemCall("Could not bind the MCP bridge socket: \(systemError())")
            }
            guard chmod(socketURL.path, 0o600) == 0 else {
                throw StudioBridgeError.systemCall("Could not secure the MCP bridge socket: \(systemError())")
            }
            guard listen(listener, 8) == 0 else {
                throw StudioBridgeError.systemCall("Could not listen on the MCP bridge socket: \(systemError())")
            }
        } catch {
            stop()
            throw error
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.acceptConnections()
        }
    }

    public func stop() {
        stateLock.lock()
        guard !stopped else {
            stateLock.unlock()
            return
        }
        stopped = true
        let descriptor = listener
        listener = -1
        let lockDescriptor = lockFile
        lockFile = -1
        stateLock.unlock()

        if descriptor >= 0 {
            shutdown(descriptor, SHUT_RDWR)
            close(descriptor)
        }
        unlink(socketURL.path)
        if lockDescriptor >= 0 {
            flock(lockDescriptor, LOCK_UN)
            close(lockDescriptor)
        }
    }

    deinit {
        stop()
    }

    private func acceptConnections() {
        while true {
            stateLock.lock()
            let descriptor = listener
            let shouldStop = stopped
            stateLock.unlock()
            guard !shouldStop, descriptor >= 0 else { return }

            let client = accept(descriptor, nil, nil)
            guard client >= 0 else {
                if errno == EINTR { continue }
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.serve(client)
            }
        }
    }

    private func serve(_ client: Int32) {
        do {
            var noSignal: Int32 = 1
            _ = setsockopt(
                client,
                SOL_SOCKET,
                SO_NOSIGPIPE,
                &noSignal,
                socklen_t(MemoryLayout<Int32>.size)
            )
            let requestData = try readLine(from: client)
            let request = try JSONDecoder().decode(StudioBridgeRequest.self, from: requestData)
            let handler = self.handler
            Task.detached {
                defer { close(client) }
                let response = await handler(request)
                guard let responseData = try? JSONEncoder().encode(response) else { return }
                writeLine(responseData, to: client)
            }
        } catch {
            defer { close(client) }
            let response = StudioBridgeResponse(id: UUID(), error: error.localizedDescription)
            if let data = try? JSONEncoder().encode(response) {
                writeLine(data, to: client)
            }
        }
    }
}

public enum StudioBridgeClient {
    public static func send(
        _ request: StudioBridgeRequest,
        socketURL: URL = StudioBridgePaths.socket
    ) throws -> StudioBridgeResponse {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw StudioBridgeError.systemCall("Could not create a bridge client socket: \(systemError())")
        }
        defer { close(descriptor) }

        var noSignal: Int32 = 1
        _ = setsockopt(
            descriptor,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &noSignal,
            socklen_t(MemoryLayout<Int32>.size)
        )
        // Long live tools (movie export, sequence renders) can run for
        // minutes before the app replies; allow a long idle wait.
        var timeout = timeval(tv_sec: 3600, tv_usec: 0)
        _ = setsockopt(
            descriptor,
            SOL_SOCKET,
            SO_RCVTIMEO,
            &timeout,
            socklen_t(MemoryLayout<timeval>.size)
        )

        var address = try unixAddress(path: socketURL.path)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, unixAddressLength(path: socketURL.path))
            }
        }
        guard connected == 0 else {
            if errno == ENOENT || errno == ECONNREFUSED {
                throw StudioBridgeError.unavailable
            }
            throw StudioBridgeError.systemCall("Could not connect to Toon Studio: \(systemError())")
        }

        let requestData = try JSONEncoder().encode(request)
        writeLine(requestData, to: descriptor)
        let responseData = try readLine(from: descriptor)
        let response = try JSONDecoder().decode(StudioBridgeResponse.self, from: responseData)
        guard response.id == request.id else {
            throw StudioBridgeError.invalidResponse
        }
        return response
    }
}

private func unixAddress(path: String) throws -> sockaddr_un {
    let pathBytes = Array(path.utf8) + [0]
    var address = sockaddr_un()
    let pathCapacity = MemoryLayout.size(ofValue: address.sun_path)
    guard pathBytes.count <= pathCapacity else {
        throw StudioBridgeError.systemCall("The MCP bridge socket path is too long.")
    }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(unixAddressLength(path: path))
    withUnsafeMutableBytes(of: &address.sun_path) { storage in
        storage.copyBytes(from: pathBytes)
    }
    return address
}

private func unixAddressLength(path: String) -> socklen_t {
    socklen_t(MemoryLayout<sa_family_t>.size + path.utf8.count + 1)
}

/// Whole scene documents and pictures travel as one message, so this only
/// stops a runaway sender.
private let maximumMessageBytes = 512 * 1024 * 1024

private func readLine(from descriptor: Int32) throws -> Data {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 256 * 1024)
    while result.count < maximumMessageBytes {
        let count = recv(descriptor, &buffer, buffer.count, 0)
        guard count > 0 else {
            throw StudioBridgeError.systemCall("Could not read the MCP bridge request: \(systemError())")
        }
        if let newline = buffer[..<count].firstIndex(of: 0x0A) {
            result.append(contentsOf: buffer[..<newline])
            return result
        }
        result.append(contentsOf: buffer[..<count])
    }
    throw StudioBridgeError.systemCall("The MCP bridge message is larger than 512 MB.")
}

private func writeLine(_ data: Data, to descriptor: Int32) {
    var bytes = Array(data) + [0x0A]
    bytes.withUnsafeMutableBytes { rawBuffer in
        guard let baseAddress = rawBuffer.baseAddress else { return }
        var sent = 0
        while sent < rawBuffer.count {
            let count = send(
                descriptor,
                baseAddress.advanced(by: sent),
                rawBuffer.count - sent,
                0
            )
            guard count > 0 else { return }
            sent += count
        }
    }
}

private func systemError() -> String {
    String(cString: strerror(errno))
}
