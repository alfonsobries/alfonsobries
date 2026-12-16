import AVFoundation
import SwiftUI
import VisionKit

struct ScannerSheet: View {
    let onFind: (String) -> Void

    var body: some View {
        CodeReader(hint: "Apunta a la etiqueta de la caja", foreign: "Ese código no es de una caja", tint: .orange) { text in
            guard let token = URL(string: text).flatMap(Router.boxToken) else { return false }
            onFind(token)
            return true
        }
    }
}

/// Reads the code that pairs the Mac.
struct CodeScanner: View {
    let onFind: (String) -> Void

    var body: some View {
        CodeReader(hint: "Apunta al código en la Mac", foreign: "Ese código no es de la Mac", tint: .primary) { text in
            guard text.hasPrefix("alfonsobries://machine") else { return false }
            onFind(text)
            return true
        }
    }
}

private struct CodeReader: View {
    let hint: String
    let foreign: String
    let tint: Color
    /// Takes what was read, and says whether it was what it expected.
    let accept: (String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var isForeign = false

    var body: some View {
        NavigationStack {
            Group {
                if access == .denied || access == .restricted {
                    ContentUnavailableView { Label("Sin permiso de cámara", systemImage: "camera") } description: { Text("Actívala en Ajustes para leer códigos.") } actions: {
                        Button("Abrir Ajustes") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(.glassProminent)
                    }
                } else if !DataScannerViewController.isSupported {
                    ContentUnavailableView("Este dispositivo no puede escanear", systemImage: "qrcode", description: Text("También puedes abrir la etiqueta con la cámara del iPhone."))
                } else if access == .authorized {
                    Scanner { text in
                        if accept(text) { dismiss() } else { isForeign = true }
                    }
                    .ignoresSafeArea()
                    .overlay(alignment: .bottom) {
                        Text(isForeign ? foreign : hint).font(.headline).padding(.horizontal, 20).padding(.vertical, 12).glassEffect().padding(.bottom, 40)
                    }
                }
            }
            .navigationTitle("Escanear").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar", systemImage: "xmark") { dismiss() } } }
        }
        .tint(tint)
        .task {
            if access == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .video); access = AVCaptureDevice.authorizationStatus(for: .video) }
        }
        .sensoryFeedback(.error, trigger: isForeign) { _, now in now }
    }
}

private struct Scanner: UIViewControllerRepresentable {
    let onRead: (String) -> Void

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onRead: (String) -> Void
        private var last: String?
        init(_ onRead: @escaping (String) -> Void) { self.onRead = onRead }

        func dataScanner(_: DataScannerViewController, didAdd items: [RecognizedItem], allItems _: [RecognizedItem]) {
            for case let .barcode(code) in items {
                guard let text = code.payloadStringValue, text != last else { continue }
                last = text
                onRead(text)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onRead) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_: DataScannerViewController, context _: Context) {}
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator _: Coordinator) { scanner.stopScanning() }
}
