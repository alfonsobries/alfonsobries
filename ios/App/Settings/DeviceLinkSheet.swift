import SwiftUI

/// Lets another device of this person in, from the code it shows.
struct DeviceLinkSheet: View {
    let api: API
    let code: String

    nonisolated struct Link: Decodable, Sendable { let code: String; let name: String }

    @State private var link: Link?
    @State private var problem: String?
    @State private var isSending = false
    @State private var isDone = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let link {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "macbook.and.iphone").font(.system(size: 52)).foregroundStyle(isDone ? .green : .indigo)
                        .contentTransition(.symbolEffect(.replace))
                    Text(isDone ? "Listo" : "¿Entrar en \(link.name)?").font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                    if isDone {
                        Text("\(link.name) ya tiene tu cuenta.").foregroundStyle(.secondary)
                    } else {
                        Text(Self.spaced(link.code)).font(.title.monospaced().weight(.semibold)).accessibilityLabel(link.code.map(String.init).joined(separator: " "))
                        Text("Sigue solo si ves este mismo código en tu otro aparato. Va a tener acceso a tu cuenta.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    Spacer(minLength: 0)
                    if !isDone {
                        Button { Task { await approve() } } label: { Text("Entrar").font(.headline).frame(maxWidth: .infinity, minHeight: 34) }
                            .buttonStyle(.glassProminent).disabled(isSending)
                    }
                } else if let problem {
                    ContentUnavailableView("No se pudo", systemImage: "clock.badge.xmark", description: Text(problem))
                } else {
                    ProgressView().frame(maxHeight: .infinity)
                }
            }
            .padding(24)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(isDone ? "Cerrar" : "Cancelar") { dismiss() } } }
        }
        .presentationDetents([.medium])
        .sensoryFeedback(.success, trigger: isDone)
        .task { await load() }
    }

    static func spaced(_ code: String) -> String { "\(code.prefix(4)) \(code.dropFirst(4))" }

    private func load() async {
        do { link = try await api.get("auth/devices/\(code)") } catch { problem = error.localizedDescription }
    }

    private func approve() async {
        isSending = true
        defer { isSending = false }
        do {
            try await api.perform("POST", "auth/devices/\(code)/approve")
            withAnimation { isDone = true }
        } catch {
            link = nil
            problem = error.localizedDescription
        }
    }
}
