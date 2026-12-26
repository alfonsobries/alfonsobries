import Foundation
import Network

/// A plain connection to something in the house. Nothing waits forever: what
/// takes too long closes the connection.
nonisolated final class Wire: Sendable {
    enum Failure: Error { case closed }

    private let connection: NWConnection

    init(host: String, port: Int, using parameters: NWParameters = .tcp) {
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(port))!, using: parameters)
    }

    func open(within seconds: Double = 6) async throws {
        let states = AsyncStream<NWConnection.State> { stream in
            connection.stateUpdateHandler = { stream.yield($0) }
            connection.start(queue: .global(qos: .userInitiated))
        }
        try await limited(seconds) {
            for await state in states {
                switch state {
                case .ready: return
                case .failed, .cancelled: throw Failure.closed
                default: continue
                }
            }
            throw Failure.closed
        }
    }

    /// Returns when the system takes the data, which only happens as fast as
    /// the other side reads it. `isLast` says there is nothing more to send.
    func send(_ data: Data, isLast: Bool = false) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, contentContext: isLast ? .finalMessage : .defaultMessage, isComplete: true, completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    func read(_ count: Int, within seconds: Double = 20) async throws -> Data {
        guard count > 0 else { return Data() }
        return try await limited(seconds) { [connection] in
            try await withCheckedThrowingContinuation { done in
                connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                    if let data, data.count == count { done.resume(returning: data) } else { done.resume(throwing: error ?? Failure.closed) }
                }
            }
        }
    }

    func readMessage(within seconds: Double) async throws -> Data {
        try await limited(seconds) { [connection] in
            try await withCheckedThrowingContinuation { done in
                connection.receiveMessage { data, _, _, error in
                    if let data { done.resume(returning: data) } else { done.resume(throwing: error ?? Failure.closed) }
                }
            }
        }
    }

    func close() { connection.cancel() }

    private func limited<T: Sendable>(_ seconds: Double, _ work: @Sendable () async throws -> T) async throws -> T {
        let alarm = Task { [connection] in
            try await Task.sleep(for: .seconds(seconds))
            connection.cancel()
        }
        defer { alarm.cancel() }
        return try await work()
    }
}
