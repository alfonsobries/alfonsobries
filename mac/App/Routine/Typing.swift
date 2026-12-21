import AppKit
import SwiftUI

/// Only takes what is typed: no paste, drag, dictation or suggestions.
private final class TypeOnlyTextView: NSTextView {
    override func paste(_: Any?) { NSSound.beep() }
    override func pasteAsPlainText(_: Any?) { NSSound.beep() }
    override func pasteAsRichText(_: Any?) { NSSound.beep() }
    override func readSelection(from _: NSPasteboard, type _: NSPasteboard.PasteboardType) -> Bool { false }
    override func readSelection(from _: NSPasteboard) -> Bool { false }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [] }
    override func menu(for _: NSEvent) -> NSMenu? { nil }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        // A key gives one character, two in some compositions.
        guard text.count <= 2 else { NSSound.beep(); return }
        super.insertText(string, replacementRange: replacementRange)
    }
}

private struct TypeOnlyField: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let view = TypeOnlyTextView()
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.inlinePredictionType = .no
        view.writingToolsBehavior = .none
        view.unregisterDraggedTypes()
        view.font = .systemFont(ofSize: 16)
        view.textColor = .white
        view.insertionPointColor = .white
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 6, height: 8)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.setAccessibilityLabel("Escribe el texto aquí")
        view.delegate = context.coordinator

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = view
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context _: Context) {
        if let view = scroll.documentView as? NSTextView, view.string != text { view.string = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) { if let view = notification.object as? NSTextView { text.wrappedValue = view.string } }
    }
}

/// A text to type again, with how far along it is and whether it has a mistake.
struct TypingChallenge: View {
    let target: String
    @Binding var typed: String
    var height: CGFloat = 110

    var body: some View {
        let match = TypingMatch(typed: typed, target: target)
        VStack(alignment: .leading, spacing: 12) {
            Text(text(done: match.correct)).font(.system(size: 17, design: .serif)).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Texto a escribir").accessibilityValue(target)
            TypeOnlyField(text: $typed).frame(height: height)
                .background(.white.opacity(0.05), in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(match.hasError ? .orange : .white.opacity(0.1)) }
            ProgressView(value: Double(match.correct), total: Double(max(match.length, 1))).tint(match.hasError ? .orange : .green)
                .accessibilityLabel(match.hasError ? "Hay un error" : "Avance")
        }
    }

    private func text(done: Int) -> AttributedString {
        var typed = AttributedString(target.prefix(done))
        typed.foregroundColor = .white
        var rest = AttributedString(target.dropFirst(done))
        rest.foregroundColor = .white.opacity(0.45)
        return typed + rest
    }
}
