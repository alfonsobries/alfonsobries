import SwiftUI

extension View {
    /// A card that reads on any background without a border.
    func card(padding: CGFloat = 16, radius: CGFloat = 24) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: radius))
    }

    /// Alerts for something that failed, worded by the error itself.
    func problem(_ title: String, _ message: Binding<String?>) -> some View {
        alert(title, isPresented: Binding { message.wrappedValue != nil } set: { if !$0 { message.wrappedValue = nil } }) {
            Button("Entendido", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

/// What a screen shows when its content couldn't load.
struct FailureView: View {
    let message: String
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No se pudo cargar", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Reintentar") { Task { await retry() } }
                .buttonStyle(.glassProminent)
        }
    }
}

/// A slim note over content that may be out of date.
struct StaleBanner: View {
    var body: some View {
        Label("Sin conexión. Ves lo último guardado.", systemImage: "wifi.slash")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.6), in: .capsule)
            .frame(maxWidth: .infinity)
    }
}
