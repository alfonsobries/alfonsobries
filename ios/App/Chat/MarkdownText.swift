import SwiftStreamingMarkdown
import SwiftUI
import UIKit

/// An answer's text. Parsed documents are kept, so scrolling back through a
/// long chat draws each answer at its final height right away.
struct MarkdownText: View {
    let text: String
    var isStreaming = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var document: RenderableDocument?

    init(text: String, isStreaming: Bool = false) {
        self.text = text
        self.isStreaming = isStreaming
        _document = State(initialValue: Self.documents.object(forKey: text as NSString)?.value)
    }

    private final class Box {
        let value: RenderableDocument
        init(_ value: RenderableDocument) { self.value = value }
    }

    private static let documents: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 160
        return cache
    }()

    @concurrent private nonisolated static func parse(_ text: String, _ config: MarkdownRenderConfig) async -> RenderableDocument {
        await MarkdownParserImpl().parse(text: text, config: config)
    }

    var body: some View {
        Group {
            if let document {
                DocumentView(renderableDocument: document, config: Self.config(animated: isStreaming))
            } else {
                Text(text).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .id(typeSize)
        .task(id: "\(typeSize)\(text)") {
            let parsed = await Self.parse(text, Self.config(animated: isStreaming))
            guard !Task.isCancelled else { return }
            document = parsed
            if !isStreaming { Self.documents.setObject(Box(parsed), forKey: text as NSString) }
        }
        .onChange(of: typeSize) { Self.documents.removeAllObjects() }
    }

    private static func fonts(_ style: UIFont.TextStyle, weight: UIFont.Weight = .regular, mono: Bool = false) -> TextFonts {
        let size = UIFont.preferredFont(forTextStyle: style).pointSize
        let normal = mono ? UIFont.monospacedSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
        func with(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont? {
            normal.fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: size) }
        }
        return TextFonts(
            normal: normal, italic: with(.traitItalic), bold: UIFont.systemFont(ofSize: size, weight: .semibold),
            boldItalic: with([.traitBold, .traitItalic]), preferredLetterSpacing: nil, preferredLineHeight: mono ? nil : (size * 1.42).rounded()
        )
    }

    private static func config(animated: Bool) -> MarkdownRenderConfig {
        let body = fonts(.body)
        let text = Color.primary
        let mono = UIFont.monospacedSystemFont(ofSize: body.normal.pointSize * 0.9, weight: .medium)

        return MarkdownRenderConfig(
            shouldAnimateText: animated && !UIAccessibility.isReduceMotionEnabled,
            blockQuoteStyle: .init(textFonts: body, textColor: .secondary),
            headingStyle: .init(
                h1Font: fonts(.title2, weight: .bold), h2Font: fonts(.title3, weight: .bold), h3Font: fonts(.headline, weight: .semibold),
                h4Font: fonts(.headline, weight: .semibold), h5Font: fonts(.headline, weight: .semibold), h6Font: fonts(.headline, weight: .semibold),
                textColor: text
            ),
            orderedListStyle: .init(textFonts: body, textColor: text),
            paragraphStyle: .init(textFonts: body, textColor: text),
            tableStyle: .init(
                textFonts: fonts(.subheadline), headerTextColor: text, regularTextColor: text,
                headerBackgroundColor: Color(.secondarySystemBackground), borderColor: Color(.separator), actionButtonColor: .secondary
            ),
            inlineStyle: .init(
                boldTextColor: text, linkTextFont: body.normal, linkTextColor: .blue, codeTextFont: mono, codeTextColor: text,
                codeBackgroundColor: Color(.secondarySystemFill), codeUnderlineColor: .clear
            ),
            codeBlockConfig: CodeBlockConfig(
                theme: .github, backgroundColor: Color(.secondarySystemBackground), foregroundColor: .secondary,
                codeTextFonts: fonts(.footnote, mono: true), chromeTextFonts: fonts(.footnote, weight: .medium)
            ),
            blockSpacing: 16,
            thematicBreakColor: Color(.separator)
        )
    }
}
