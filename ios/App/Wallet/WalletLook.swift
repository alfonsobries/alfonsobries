import SwiftUI
import UniformTypeIdentifiers

extension WalletDocument.Kind {
    var colors: [Color] {
        switch self {
        case .passport: [Color(red: 0.07, green: 0.36, blue: 0.27), Color(red: 0.02, green: 0.20, blue: 0.15)]
        case .visa: [Color(red: 0.16, green: 0.38, blue: 0.72), Color(red: 0.08, green: 0.20, blue: 0.47)]
        case .ine: [Color(red: 0.70, green: 0.17, blue: 0.42), Color(red: 0.43, green: 0.08, blue: 0.30)]
        case .curp: [Color(red: 0.45, green: 0.33, blue: 0.16), Color(red: 0.27, green: 0.19, blue: 0.08)]
        case .birth: [Color(red: 0.10, green: 0.42, blue: 0.50), Color(red: 0.03, green: 0.24, blue: 0.31)]
        case .marriage: [Color(red: 0.40, green: 0.26, blue: 0.62), Color(red: 0.23, green: 0.13, blue: 0.41)]
        case .license: [Color(red: 0.72, green: 0.33, blue: 0.10), Color(red: 0.48, green: 0.17, blue: 0.06)]
        }
    }

    var symbol: String {
        switch self {
        case .passport: "globe.americas.fill"
        case .visa: "airplane"
        case .ine: "person.text.rectangle.fill"
        case .curp: "person.badge.key.fill"
        case .birth: "figure.and.child.holdinghands"
        case .marriage: "heart.text.square.fill"
        case .license: "car.fill"
        }
    }
}

extension WalletExpiry.Level {
    var color: Color {
        switch self {
        case .fine: .secondary
        case .soon: .yellow
        case .near: .orange
        case .urgent, .expired: .red
        }
    }

    var symbol: String {
        switch self {
        case .fine: "checkmark.circle.fill"
        case .soon: "clock.fill"
        case .near, .urgent: "exclamationmark.triangle.fill"
        case .expired: "xmark.octagon.fill"
        }
    }
}

/// Copies what a form asks for. It leaves the clipboard on its own after a
/// while, and reaches the Mac too, where most forms are filled in.
enum WalletClipboard {
    private static let lifetime: TimeInterval = 10 * 60

    static func copy(_ text: String) {
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: [.expirationDate: Date.now.addingTimeInterval(lifetime)])
    }
}

/// A button that copies and says so.
struct WalletCopyButton: View {
    let label: String
    let text: String
    var tint: Color = .primary
    @State private var copies = 0
    @State private var isDone = false

    var body: some View {
        Button {
            WalletClipboard.copy(text)
            copies += 1
            AccessibilityNotification.Announcement("Copiado").post()
        } label: {
            Image(systemName: isDone ? "checkmark" : "doc.on.doc").font(.system(size: 17, weight: .semibold)).foregroundStyle(tint).contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Copiar \(label)")
        .sensoryFeedback(.success, trigger: copies)
        .task(id: copies) {
            guard copies > 0 else { return }
            isDone = true
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { isDone = false }
        }
    }
}

struct WalletDateFormats: View {
    let day: Day
    let onChoose: (String) -> Void

    var body: some View {
        ForEach(WalletDate.allCases, id: \.self) { style in
            Button { onChoose(style.text(day)) } label: { Text(style.text(day)); Text(style.name) }
        }
    }
}

struct WalletExpiryLabel: View {
    let expiry: WalletExpiry

    var body: some View {
        let level = expiry.level()
        Label { Text(expiry.text()) } icon: { Image(systemName: level.symbol).foregroundStyle(level == .fine ? .green : level.color) }
    }
}

/// What expires within a year, for the summary page.
struct WalletWidget: View {
    let store: WalletStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(store.expiring.prefix(3)) { document in
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        Text(document.title).fixedSize()
                        Spacer(minLength: 8)
                        remaining(document).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(document.title)
                        remaining(document)
                    }
                }
                .font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func remaining(_ document: WalletDocument) -> some View {
        if let expiry = document.expiry { WalletExpiryLabel(expiry: expiry).foregroundStyle(.secondary) }
    }
}
