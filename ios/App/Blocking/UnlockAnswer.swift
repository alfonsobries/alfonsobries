import SwiftUI

/// One request as the API sends it.
nonisolated struct UnlockRequest: Codable, Identifiable, Equatable, Sendable {
    let id: Int
    let group: String
    let app: String?
    /// The time asked for.
    let minutes: Int?
    let message: String?
    let status: String
    let requester: String
    let until: Date?
    let expiresAt: Date

    var subject: String { app ?? group }
    var question: String { "\(requester) pide usar \(subject)" + (minutes.map { " por \(BlockText.duration($0))" } ?? "") }
}

/// Requests waiting for this parent's answer, for the Resumen page.
@Observable
final class UnlockInbox {
    private(set) var waiting: [UnlockRequest] = []
    private let api: API

    init(api: API) { self.api = api }

    nonisolated struct Lists: Decodable, Sendable { let toAnswer: [UnlockRequest] }

    func refresh() async {
        guard let lists: Lists = try? await api.get("unlock-requests") else { return }
        waiting = lists.toAnswer
    }
}

/// The Resumen card: who asks for time on what.
struct UnlockInboxCard: View {
    let inbox: UnlockInbox
    @Environment(Router.self) private var router

    var body: some View {
        if !inbox.waiting.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("Piden tiempo", systemImage: "hourglass").font(.headline)
                ForEach(inbox.waiting) { request in
                    Button { router.unlockRequestID = request.id } label: {
                        HStack {
                            Text(request.question).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .card(padding: 18)
        }
    }
}

/// Where the other parent answers: how long, or no.
struct UnlockAnswerSheet: View {
    let api: API
    let id: Int
    var answered: () -> Void = {}

    @State private var request: UnlockRequest?
    @State private var problem: String?
    @State private var isSending = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let request {
                    VStack(spacing: 8) {
                        Image(systemName: "hourglass").font(.largeTitle).foregroundStyle(.indigo)
                        Text(request.question).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                        if let message = request.message {
                            Text("“\(message)”").font(.body).multilineTextAlignment(.center).textSelection(.enabled)
                        }
                        Text(detail(request)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)
                    if request.status == "pending" {
                        VStack(spacing: 10) {
                            if let asked = request.minutes {
                                choice("Sí, \(BlockText.duration(asked))", isMain: true) { await answer(asked) }
                            }
                            ForEach(Unlocks.choices.filter { $0 != request.minutes }, id: \.self) { minutes in
                                choice(BlockText.duration(minutes), isMain: request.minutes == nil) { await answer(minutes) }
                            }
                            choice("Resto del día", isMain: request.minutes == nil) { await answer(minutesToMidnight) }
                            Button(role: .destructive) { Task { await answer(0) } } label: {
                                Text("No").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.bordered).tint(.red)
                        }
                        .disabled(isSending)
                    }
                } else {
                    ProgressView().frame(maxHeight: .infinity)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle("Tiempo de pantalla")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } } }
        }
        .problem("Permiso", $problem)
        .task { await load() }
    }

    @ViewBuilder private func choice(_ label: String, isMain: Bool, action: @escaping () async -> Void) -> some View {
        let button = Button { Task { await action() } } label: {
            Text(label).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
        }
        .tint(.indigo)
        if isMain { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
    }

    private func detail(_ request: UnlockRequest) -> String {
        switch request.status {
        case "approved": request.until.map { "Ya tiene permiso hasta las \(Format.time($0))." } ?? "Ya tiene permiso."
        case "denied": "Ya le dijiste que no."
        case "expired": "La solicitud venció."
        default: "Elige cuánto tiempo. Solo se libera esa app."
        }
    }

    private var minutesToMidnight: Int {
        let midnight = Calendar.current.startOfDay(for: .now.addingTimeInterval(24 * 60 * 60))
        return max(15, Int(midnight.timeIntervalSinceNow / 60))
    }

    private func load() async {
        do {
            request = try await api.get("unlock-requests/\(id)")
        } catch {
            problem = error.localizedDescription
        }
    }

    private func answer(_ minutes: Int) async {
        isSending = true
        defer { isSending = false }
        do {
            request = try await api.send("POST", "unlock-requests/\(id)/answer", ["minutes": .int(minutes)])
            answered()
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
