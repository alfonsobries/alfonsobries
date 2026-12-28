import Foundation
import WidgetKit

/// What the widgets know of the groups: their schedules and what was asked for
/// them, without which apps they have.
nonisolated struct BlockBoard: Codable, Equatable, Sendable {
    struct Group: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        var schedule: BlockSchedule
        /// When time the other parent gave the whole group ends.
        var givenUntil: Date?
        /// When a request for the whole group stops waiting for an answer.
        var waitingUntil: Date?

        enum State: Equatable {
            case open, blocked, waiting
            case given(until: Date)
        }

        func state(at now: Date) -> State {
            guard schedule.isBlocked(at: now) else { return .open }
            if let givenUntil, now < givenUntil { return .given(until: givenUntil) }
            if let waitingUntil, now < waitingUntil { return .waiting }
            return .blocked
        }

        /// The next moments it may look different, starting with `now`.
        func moments(from now: Date, limit: Int = 6) -> [Date] {
            var moments = [now]
            while moments.count < limit, let last = moments.last {
                let next = [schedule.change(after: last), givenUntil, waitingUntil].compactMap(\.self).filter { $0 > last }.min()
                guard let next else { break }
                moments.append(next)
            }
            return moments
        }
    }

    var groups: [Group] = []
    var partner = "Saida"
    /// Why the last tap on a widget did nothing, and until when to say it.
    var problem: String?
    var problemUntil: Date?

    static let kind = "blocking"
    private static let key = "blocking-board"

    static func load() -> BlockBoard {
        Vault.get(key).flatMap { try? JSONDecoder().decode(BlockBoard.self, from: Data($0.utf8)) } ?? BlockBoard()
    }

    /// Keeps it and redraws the widgets, only when something changed.
    func share() {
        guard self != Self.load() else { return }
        Vault.set((try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) }, for: Self.key)
        WidgetCenter.shared.reloadTimelines(ofKind: Self.kind)
    }

    static func say(_ problem: String, now: Date = .now) {
        var board = load()
        board.problem = problem
        board.problemUntil = now.addingTimeInterval(5 * 60)
        board.share()
    }
}
