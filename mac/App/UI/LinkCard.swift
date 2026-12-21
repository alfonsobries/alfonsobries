import CoreImage.CIFilterBuiltins
import SwiftUI

/// Signs this Mac in with a code the phone approves.
struct LinkCard: View {
    let link: DeviceLink

    var body: some View {
        VStack(spacing: 10) {
            switch link.phase {
            case .idle:
                Text("Aires, VPN y traductor").font(.headline)
                Text("Entra con tu iPhone para usarlos aquí.").foregroundStyle(.secondary)
                Button("Entrar") { link.start() }.buttonStyle(.borderedProminent).controlSize(.large)
            case .opening:
                ProgressView().frame(height: 80)
            case let .showing(code):
                Text("Escanéalo con la cámara de tu iPhone").font(.headline)
                if let image = Self.code(for: DeviceLink.address(code)) {
                    Image(nsImage: image).interpolation(.none).resizable().frame(width: 170, height: 170).padding(10).background(.white, in: .rect(cornerRadius: 14))
                        .accessibilityLabel("Código QR para entrar")
                }
                Text("\(code.prefix(4)) \(code.dropFirst(4))").font(.title2.monospaced().weight(.semibold)).textSelection(.enabled)
                Button("Cancelar") { link.cancel() }.buttonStyle(.borderless)
            case .expired:
                Text("El código venció").font(.headline)
                Button("Pedir otro") { link.start() }
            case let .failed(message):
                Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Reintentar") { link.start() }
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 6)
        .panelCard()
    }

    static func code(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}
