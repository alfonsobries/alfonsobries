import SwiftUI

/// What a document says, typed in or read from its scan.
struct WalletEditor: View {
    private struct Line: Identifiable {
        let id = UUID()
        var label = ""
        var value = ""
    }

    let store: WalletStore
    let document: WalletDocument
    let suggested: [WalletField: String]

    @Environment(\.dismiss) private var dismiss
    @State private var fields: [WalletField: String]
    @State private var extras: [Line]
    @State private var isSaving = false
    @State private var problem: String?

    init(store: WalletStore, document: WalletDocument, suggested: [WalletField: String] = [:]) {
        self.store = store
        self.document = document
        self.suggested = suggested
        let current = document.kind.fields.reduce(into: [WalletField: String]()) { $0[$1] = document[$1] }
        _fields = State(initialValue: current.merging(suggested) { $1 })
        _extras = State(initialValue: document.extras.map { Line(label: $0.label, value: $0.value) })
    }

    var body: some View {
        NavigationStack {
            Form {
                if !suggested.isEmpty {
                    Section { Label("Esto se leyó del escaneo. Compáralo con el documento antes de guardar.", systemImage: "text.viewfinder").font(.subheadline) }
                }
                Section { ForEach(document.kind.fields) { row($0) } }
                Section {
                    ForEach($extras) { $extra in
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("Qué es", text: $extra.label).font(.footnote).foregroundStyle(.secondary)
                            TextField("Dato", text: $extra.value).autocorrectionDisabled()
                        }
                    }
                    .onDelete { extras.remove(atOffsets: $0) }
                    if extras.count < 20 { Button("Agregar otro dato", systemImage: "plus") { extras.append(Line()) } }
                } header: { Text("Otros datos") } footer: { Text("Lo que también te piden y no está arriba.") }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(document.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar", systemImage: "checkmark") { Task { await save() } }.disabled(isSaving || !isComplete) }
            }
            .problem("No se pudo guardar", $problem)
            .interactiveDismissDisabled(isSaving)
        }
        .tint(.indigo)
    }

    @ViewBuilder private func row(_ field: WalletField) -> some View {
        if field.isDate {
            WalletDateField(label: field.label, isNew: suggested[field] != nil, text: Binding { fields[field] } set: { fields[field] = $0 })
        } else {
            VStack(alignment: .leading, spacing: 4) {
                WalletFieldLabel(text: field.label(on: document.kind), isNew: suggested[field] != nil)
                TextField(field.label(on: document.kind), text: Binding { fields[field] ?? "" } set: { fields[field] = $0 }, prompt: Text(field.hint(on: document.kind)))
                    .font(field.isCode ? .system(.body, design: .monospaced) : .body)
                    .textInputAutocapitalization(field.isCode ? .characters : .words).autocorrectionDisabled()
            }
        }
    }

    /// An extra needs both parts, or neither.
    private var isComplete: Bool { extras.allSatisfy { ($0.label.orNil == nil) == ($0.value.orNil == nil) } }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await store.save(document.id, fields: fields.mapValues(\.trimmed), extras: extras.compactMap { $0.label.orNil == nil ? nil : .init(label: $0.label, value: $0.value) })
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}

private struct WalletFieldLabel: View {
    let text: String
    let isNew: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.footnote).foregroundStyle(.secondary)
            if isNew { Text("Leído").font(.caption2.weight(.bold)).foregroundStyle(.indigo).padding(.horizontal, 6).padding(.vertical, 2).background(.indigo.opacity(0.14), in: .capsule) }
        }
    }
}

private struct WalletDateField: View {
    let label: String
    let isNew: Bool
    @Binding var text: String?

    var body: some View {
        HStack {
            WalletFieldLabel(text: label, isNew: isNew)
            Spacer()
            if let current = text {
                DatePicker(label, selection: Binding { Day(current).date } set: { text = Day($0).text }, displayedComponents: .date).labelsHidden()
                Button("Quitar \(label.lowercasedFirst)", systemImage: "xmark.circle.fill") { text = nil }.labelStyle(.iconOnly).foregroundStyle(.tertiary).buttonStyle(.plain)
            } else {
                Button("Poner fecha") { text = Day(.now).text }
            }
        }
        .frame(minHeight: 36)
    }
}
