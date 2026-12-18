import Foundation
import MCP

actor DrainingStdioTransport: Transport {
    private let base = StdioTransport()
    private let messageStream: AsyncThrowingStream<Data, Error>
    private let messageContinuation: AsyncThrowingStream<Data, Error>.Continuation
    private var pendingRequests: [String: Int] = [:]
    private var inputEnded = false
    private var drainError: String?
    private var drainWaiters: [CheckedContinuation<Void, Error>] = []

    nonisolated let logger = StdioTransport().logger

    init() {
        var continuation: AsyncThrowingStream<Data, Error>.Continuation!
        messageStream = AsyncThrowingStream { continuation = $0 }
        messageContinuation = continuation
    }

    func connect() async throws {
        try await base.connect()
        Task {
            do {
                let incoming = await base.receive()
                for try await message in incoming {
                    recordRequests(in: message)
                    messageContinuation.yield(message)
                }
                finishInput()
            } catch {
                finishInput(error: error.localizedDescription)
            }
        }
    }

    func disconnect() async {
        await base.disconnect()
        finishInput()
    }

    func send(_ message: Data) async throws {
        do {
            try await base.send(message)
            recordResponses(in: message)
        } catch {
            finishInput(error: error.localizedDescription)
            throw error
        }
    }

    func receive() -> AsyncThrowingStream<Data, Error> {
        messageStream
    }

    func waitUntilDrained() async throws {
        if let drainError {
            throw StdioDrainError(message: drainError)
        }
        guard !inputEnded || !pendingRequests.isEmpty else { return }
        try await withCheckedThrowingContinuation { continuation in
            drainWaiters.append(continuation)
        }
    }

    private func recordRequests(in data: Data) {
        for object in messageObjects(in: data) {
            guard object["method"] is String, let id = object["id"] else { continue }
            let key = idKey(id)
            pendingRequests[key, default: 0] += 1
        }
    }

    private func recordResponses(in data: Data) {
        for object in messageObjects(in: data) {
            guard object["method"] == nil,
                  object["id"] != nil,
                  object["result"] != nil || object["error"] != nil,
                  let id = object["id"] else {
                continue
            }
            let key = idKey(id)
            if let count = pendingRequests[key] {
                if count <= 1 {
                    pendingRequests.removeValue(forKey: key)
                } else {
                    pendingRequests[key] = count - 1
                }
            }
        }
        resumeDrainWaitersIfReady()
    }

    private func messageObjects(in data: Data) -> [[String: Any]] {
        guard let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return []
        }
        if let objects = value as? [[String: Any]] {
            return objects
        }
        if let object = value as? [String: Any] {
            return [object]
        }
        return []
    }

    private func idKey(_ value: Any) -> String {
        if let string = value as? String {
            return "s:\(string)"
        }
        return "n:\(String(describing: value))"
    }

    private func finishInput(error: String? = nil) {
        inputEnded = true
        if let error {
            drainError = error
            pendingRequests.removeAll()
            messageContinuation.finish(throwing: StdioDrainError(message: error))
        } else {
            messageContinuation.finish()
        }
        resumeDrainWaitersIfReady()
    }

    private func resumeDrainWaitersIfReady() {
        guard inputEnded, pendingRequests.isEmpty else { return }
        let error = drainError.map { StdioDrainError(message: $0) }
        let waiters = drainWaiters
        drainWaiters.removeAll()
        for waiter in waiters {
            if let error {
                waiter.resume(throwing: error)
            } else {
                waiter.resume()
            }
        }
    }
}

private struct StdioDrainError: LocalizedError {
    var message: String

    var errorDescription: String? { message }
}
