import SwiftUI
import UIKit

/// One emoji, picked from the system's own emoji keyboard.
struct EmojiField: View {
    @Binding var emoji: String
    var size: CGFloat = 84
    @State private var isPicking = false

    var body: some View {
        ZStack {
            EmojiKeyboard(emoji: $emoji, isActive: $isPicking).opacity(0.02)
            Text(emoji).font(.system(size: size * 0.55)).allowsHitTesting(false)
        }
        .frame(width: size, height: size)
        .background(Color(.tertiarySystemFill), in: .circle)
        .overlay { Circle().strokeBorder(.tint, lineWidth: isPicking ? 2.5 : 0) }
        .contentShape(.circle)
        .onTapGesture { isPicking = true }
        .accessibilityElement()
        .accessibilityLabel("Emoji: \(emoji)")
        .accessibilityHint("Toca para cambiarlo")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isPicking = true }
    }
}

private struct EmojiKeyboard: UIViewRepresentable {
    @Binding var emoji: String
    @Binding var isActive: Bool

    final class Field: UITextField {
        // The system only opens on emoji when the field claims that keyboard.
        override var textInputContextIdentifier: String? { "" }
        override var textInputMode: UITextInputMode? { UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } }
        override func caretRect(for _: UITextPosition) -> CGRect { .zero }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: EmojiKeyboard
        init(_ parent: EmojiKeyboard) { self.parent = parent }

        func textField(_ field: UITextField, shouldChangeCharactersIn _: NSRange, replacementString text: String) -> Bool {
            if let character = text.last, character.isEmoji {
                parent.emoji = String(character)
                field.resignFirstResponder()
            }
            return false
        }

        func textFieldDidEndEditing(_: UITextField) { parent.isActive = false }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.isAccessibilityElement = false
        field.tintColor = .clear
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if isActive, !field.isFirstResponder { Task { @MainActor in field.becomeFirstResponder() } }
    }
}

nonisolated extension Character {
    var isEmoji: Bool {
        guard let first = unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation || (first.properties.isEmoji && (unicodeScalars.count > 1 || first.value > 0x238C))
    }
}
