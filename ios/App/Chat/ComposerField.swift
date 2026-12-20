import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The message field. A system text view, because a SwiftUI text field only
/// takes text: this one also takes pasted photos and screenshots.
struct ComposerField: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String
    @Binding var isFocused: Bool
    var maxLines = 7
    let pasteImages: ([UIImage]) -> Void

    func makeUIView(context: Context) -> PastingTextView {
        let view = PastingTextView()
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 15, left: 0, bottom: 15, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.delegate = context.coordinator
        view.placeholder.text = placeholder
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.accessibilityLabel = placeholder
        return view
    }

    func updateUIView(_ view: PastingTextView, context: Context) {
        context.coordinator.parent = self
        view.pasteImages = pasteImages
        if view.text != text {
            view.text = text
            view.refreshPlaceholder()
        }
        if isFocused, !view.isFirstResponder, view.window != nil {
            DispatchQueue.main.async { view.becomeFirstResponder() }
        } else if !isFocused, view.isFirstResponder {
            DispatchQueue.main.async { view.resignFirstResponder() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PastingTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 240
        let fit = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let insets = view.textContainerInset.top + view.textContainerInset.bottom
        let tallest = ceil((view.font?.lineHeight ?? 22) * CGFloat(maxLines) + insets)
        let scrolls = fit > tallest
        if view.isScrollEnabled != scrolls { DispatchQueue.main.async { view.isScrollEnabled = scrolls } }
        return CGSize(width: width, height: min(fit, tallest))
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerField

        init(parent: ComposerField) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
            (view as? PastingTextView)?.refreshPlaceholder()
        }

        func textViewDidBeginEditing(_: UITextView) { if !parent.isFocused { parent.isFocused = true } }

        func textViewDidEndEditing(_: UITextView) { if parent.isFocused { parent.isFocused = false } }
    }
}

final class PastingTextView: UITextView {
    let placeholder = UILabel()
    var pasteImages: ([UIImage]) -> Void = { _ in }

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholder.textColor = .placeholderText
        placeholder.font = .preferredFont(forTextStyle: .body)
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.isAccessibilityElement = false
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholder.topAnchor.constraint(equalTo: topAnchor, constant: 15),
        ])
        pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.image.identifier, UTType.text.identifier])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refreshPlaceholder() { placeholder.isHidden = !text.isEmpty }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    /// The Paste menu item.
    override func paste(_ sender: Any?) {
        let board = UIPasteboard.general
        if board.hasImages, !board.hasStrings, let images = board.images, !images.isEmpty {
            pasteImages(images)
        } else {
            super.paste(sender)
        }
    }

    /// The keyboard's paste suggestion and drops arrive as item providers.
    override func paste(itemProviders: [NSItemProvider]) {
        let images = itemProviders.filter { $0.canLoadObject(ofClass: UIImage.self) && !$0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }
        guard !images.isEmpty else { return super.paste(itemProviders: itemProviders) }
        for provider in images {
            provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                guard let image = object as? UIImage else { return }
                DispatchQueue.main.async { self?.pasteImages([image]) }
            }
        }
    }
}
