import Foundation

/// The app's live connection: what the API broadcasts arrives here. Speaks the
/// Pusher protocol, authorizes private channels through the API, and
/// reconnects on its own while the app is in front.
@Observable
final class Realtime {
    struct Message: Sendable {
        let event: String
        let data: Data
    }

    private(set) var isConnected = false

    @ObservationIgnored private let api: API
    @ObservationIgnored private var channels: Set<String> = []
    @ObservationIgnored private var listeners: [UUID: (Message) -> Void] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var socket: URLSessionWebSocketTask?

    init(api: API) { self.api = api }

    func subscribe(_ channel: String) {
        guard channels.insert(channel).inserted, isConnected else { return }
        restart()
    }

    func unsubscribe(_ channel: String) { channels.remove(channel) }

    func listen(_ handler: @escaping (Message) -> Void) -> UUID {
        let id = UUID()
        listeners[id] = handler
        return id
    }

    func stopListening(_ id: UUID) { listeners[id] = nil }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard let self else { return }
                let began = Date.now
                await self.connect()
                self.isConnected = false
                // A connection that held is a fresh start; one that keeps
                // failing waits longer each time.
                attempt = began.timeIntervalSinceNow < -30 ? 0 : attempt + 1
                try? await Task.sleep(for: .seconds(min(20, pow(2, Double(attempt)) * 0.5)))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        isConnected = false
    }

    private func restart() {
        stop()
        start()
    }

    private nonisolated struct Frame: Decodable {
        let event: String
        let data: JSON?

        /// Pusher wraps the payload as a JSON string inside the JSON.
        var payload: Data {
            switch data {
            case let .string(text): Data(text.utf8)
            case let .some(value): (try? JSONEncoder().encode(value)) ?? Data()
            case .none: Data()
            }
        }
    }

    private func connect() async {
        let url = URL(string: "wss://\(Config.socketHost)/app/\(Config.socketKey)?protocol=7&client=swift&version=2.0")!
        let socket = URLSession.shared.webSocketTask(with: url)
        self.socket = socket
        socket.resume()

        let pinger = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                try? await socket.send(.string(#"{"event":"pusher:ping","data":{}}"#))
            }
        }
        defer {
            pinger.cancel()
            socket.cancel(with: .goingAway, reason: nil)
        }

        while !Task.isCancelled {
            guard let received = try? await socket.receive() else { return }
            let text: String = switch received {
            case let .string(value): value
            case let .data(value): String(decoding: value, as: UTF8.self)
            @unknown default: ""
            }

            guard let frame = try? JSONDecoder().decode(Frame.self, from: Data(text.utf8)) else { continue }

            switch frame.event {
            case "pusher:connection_established":
                nonisolated struct Hello: Decodable { let socket_id: String }
                guard let id = (try? JSONDecoder().decode(Hello.self, from: frame.payload))?.socket_id else { return }
                for channel in channels {
                    guard await join(channel, socketID: id, over: socket) else { return }
                }
                isConnected = true
            case "pusher:ping":
                try? await socket.send(.string(#"{"event":"pusher:pong","data":{}}"#))
            case "pusher:error":
                return
            case let event where event.hasPrefix("pusher"):
                continue
            default:
                let message = Message(event: frame.event, data: frame.payload)
                listeners.values.forEach { $0(message) }
            }
        }
    }

    private func join(_ channel: String, socketID: String, over socket: URLSessionWebSocketTask) async -> Bool {
        nonisolated struct Grant: Decodable { let auth: String }

        guard let raw = try? await api.data("POST", "broadcasting/auth", body: ["socket_id": .string(socketID), "channel_name": .string(channel)]),
              let grant = try? JSONDecoder().decode(Grant.self, from: raw),
              let message = try? JSONEncoder().encode(JSON.object(["event": "pusher:subscribe", "data": ["channel": .string(channel), "auth": .string(grant.auth)]]))
        else {
            return false
        }

        return (try? await socket.send(.string(String(decoding: message, as: UTF8.self)))) != nil
    }
}
