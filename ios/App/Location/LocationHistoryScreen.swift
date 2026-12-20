import SwiftUI

/// Turns the location history on or off. The history itself is only kept,
/// never shown: the app has no way to read it back.
struct LocationHistoryScreen: View {
    @State private var history = LocationHistory.shared
    @State private var problem: String?
    @State private var isConfirmingDelete = false
    @State private var isDeleting = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                Toggle("Guardar mi historial", isOn: Binding { history.isOn } set: { history.setOn($0) })
            } footer: {
                Text("Guarda los lugares donde estuviste, usando poca batería. Se guarda cifrado y no se muestra en la app.")
            }

            if history.isOn {
                Section {
                    LabeledContent("Estado", value: status)
                    if let need {
                        Button(need.action) { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                    }
                } footer: {
                    if let note = need?.message ?? history.problem { Text(note) }
                }
            }

            Section {
                Button(role: .destructive) { isConfirmingDelete = true } label: {
                    HStack {
                        Text("Borrar todo mi historial")
                        if isDeleting { Spacer(); ProgressView() }
                    }
                }
                .disabled(isDeleting)
            }
        }
        .navigationTitle("Historial de ubicación")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("¿Borrar todo tu historial?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Borrar todo", role: .destructive) { Task { await deleteAll() } }
        } message: {
            Text("Se borra de este iPhone y del servidor. No se puede deshacer.")
        }
        .problem("Historial", $problem)
    }

    private var status: String {
        if need != nil { return "Detenido" }
        if !history.pending.isEmpty { return "Guardando" }
        return "Guardando en segundo plano"
    }

    private var need: (message: String, action: String)? {
        switch history.authorization {
        case .authorizedAlways:
            history.isPrecise ? nil : ("Con la ubicación aproximada el historial sale muy impreciso. Activa \"Ubicación exacta\".", "Abrir Ajustes")
        case .notDetermined:
            nil
        default:
            ("Para guardar el historial con la app cerrada, elige \"Siempre\" en Ubicación.", "Abrir Ajustes")
        }
    }

    private func deleteAll() async {
        isDeleting = true
        defer { isDeleting = false }
        do { try await history.deleteAll() } catch { problem = error.localizedDescription }
    }
}
