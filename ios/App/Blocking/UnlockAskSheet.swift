import SwiftUI

/// Where one asks the other parent for time: how long, and a message if it helps.
struct UnlockAskSheet: View {
    let draft: Unlocks.Draft
    /// Sends it, and returns why it couldn't.
    let send: (Int, String?) async -> String?

    @State private var minutes = Unlocks.choices[0]
    @State private var message = ""
    @State private var problem: String?
    @State private var isSending = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Tiempo", selection: $minutes) {
                        ForEach(Unlocks.choices, id: \.self) { Text(BlockText.duration($0)).tag($0) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                } header: {
                    Text("Cuánto tiempo para \(draft.subject)").textCase(nil)
                }
                Section("Mensaje") {
                    TextField("Opcional", text: $message, axis: .vertical)
                        .lineLimit(2 ... 5)
                        .accessibilityLabel("Mensaje para \(Unlocks.partnerName)")
                        .onChange(of: message) { _, text in
                            if text.count > Unlocks.messageLimit { message = String(text.prefix(Unlocks.messageLimit)) }
                        }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Pedirle a \(Unlocks.partnerName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isSending { ProgressView() } else { Button("Pedir") { Task { await submit() } } }
                }
            }
        }
        .tint(.indigo)
        .interactiveDismissDisabled(isSending)
        .problem("Bloqueo", $problem)
    }

    private func submit() async {
        isSending = true
        defer { isSending = false }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        problem = await send(minutes, text.isEmpty ? nil : text)
        if problem == nil { dismiss() }
    }
}
