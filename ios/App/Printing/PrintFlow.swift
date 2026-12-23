import SwiftUI

/// Opens what arrived and hands it to the editor. The app and the share sheet
/// both start here.
struct PrintFlow: View {
    let load: () async throws -> [PrintItem]
    let finder: PrinterFinder
    let close: () -> Void

    @State private var session: PrintSession?
    @State private var problem: String?

    var body: some View {
        ZStack {
            if let session {
                PrintEditor(session: session, finder: finder, close: close)
            } else if let problem {
                ContentUnavailableView {
                    Label("No se pudo abrir", systemImage: "doc.questionmark")
                } description: {
                    Text(problem)
                } actions: {
                    Button("Cerrar", action: close).buttonStyle(.glassProminent).controlSize(.large)
                }
                .background(Color(.systemGroupedBackground))
            } else {
                VStack(spacing: 16) {
                    ProgressView().controlSize(.large)
                    Text("Abriendo").font(.headline)
                    Button("Cancelar", action: close).controlSize(.large)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))
            }
        }
        .task {
            guard session == nil, problem == nil else { return }
            do { session = PrintSession(items: try await load()) } catch { problem = (error as? LocalizedError)?.errorDescription ?? "Vuelve a intentar." }
        }
    }
}
