import SwiftUI

/// One request as the API sends it.
nonisolated struct UnlockRequest: Codable, Identifiable, Equatable, Sendable {
    let id: Int
    let group: String
    let app: String?
    let status: String
    let requester: String
    let until: Date?
    let expiresAt: Date

    var subject: String { app ?? group }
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
                            Text("\(request.requester) pide usar \(request.subject)").foregroundStyle(.primary)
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

    private static let choices: [(String, Int)] = [("15 minutos", 15), ("30 minutos", 30), ("1 hora", 60), ("2 horas", 120)]

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let request {
                    VStack(spacing: 8) {
                        Image(systemName: "hourglass").font(.largeTitle).foregroundStyle(.indigo)
                        Text("\(request.requester) pide usar \(request.subject)").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                        Text(detail(request)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)
                    if request.status == "pending" {
                        VStack(spacing: 10) {
                            ForEach(Self.choices, id: \.1) { label, minutes in
                                choice(label) { await answer(minutes) }
                            }
                            choice("Resto del día") { await answer(minutesToMidnight) }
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

    private func choice(_ label: String, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Text(label).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent).tint(.indigo)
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
