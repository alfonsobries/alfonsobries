import SwiftStreamingMarkdown
import SwiftUI
import UIKit

/// An answer's text, in pieces: while it is being written only the last one
/// changes, so a long answer doesn't cost more with every word.
struct MarkdownText: View, Equatable {
    let text: String
    var isStreaming = false

    nonisolated static func == (one: Self, other: Self) -> Bool { one.isStreaming == other.isStreaming && one.text == other.text }

    var body: some View {
        let pieces = Self.pieces(of: text)
        VStack(alignment: .leading, spacing: 16) {
            ForEach(pieces.indices, id: \.self) { index in
                MarkdownPiece(text: pieces[index], isStreaming: isStreaming && index == pieces.count - 1).equatable()
            }
        }
    }

    /// Gets answers ready before they show, so they come in at their final height.
    static func prepare(_ messages: some Sequence<ChatMessage>) async {
        for message in messages where message.role == .assistant {
            for case let .text(text) in message.parts {
                for piece in pieces(of: text) { await MarkdownPiece.prepare(piece) }
            }
        }
    }

    /// Cuts between paragraphs, never inside code nor before something that may
    /// belong to what is above, such as the next item of a list. Where it cuts
    /// depends only on what came before, so more text never moves a cut.
    nonisolated static func pieces(of text: String, atLeast size: Int = 400) -> [String] {
        guard text.utf8.count > size else { return [text] }
        var pieces: [String] = []
        var current: [Substring] = []
        var length = 0
        var fence: Substring?
        var isAfterBlank = false

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let content = line.drop { $0 == " " }
            if isAfterBlank, fence == nil, length > size, startsOnItsOwn(line) {
                pieces.append(current.joined(separator: "\n").trimmed)
                current = []
                length = 0
            }
            if let open = fence {
                if content.hasPrefix(open), content.allSatisfy({ $0 == open.first || $0 == " " }) { fence = nil }
            } else if content.hasPrefix("```") || content.hasPrefix("~~~") {
                fence = content.prefix { $0 == content.first }
            }
            current.append(line)
            length += line.utf8.count + 1
            isAfterBlank = content.isEmpty
        }
        pieces.append(current.joined(separator: "\n"))
        return pieces
    }

    private nonisolated static func startsOnItsOwn(_ line: Substring) -> Bool {
        guard let first = line.first else { return false }
        return first.isLetter || first == "#" || first == "¿" || first == "¡" || line.hasPrefix("**")
    }
}

/// Parsed documents are kept, so scrolling back through a long chat draws each
/// answer at its final height right away.
private struct MarkdownPiece: View, Equatable {
    let text: String
    var isStreaming = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var document: RenderableDocument?

    nonisolated static func == (one: Self, other: Self) -> Bool { one.isStreaming == other.isStreaming && one.text == other.text }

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
        cache.countLimit = 400
        return cache
    }()

    static func prepare(_ text: String) async {
        guard documents.object(forKey: text as NSString) == nil else { return }
        documents.setObject(Box(await parse(text, config)), forKey: text as NSString)
    }

    @concurrent private nonisolated static func parse(_ text: String, _ config: MarkdownRenderConfig) async -> RenderableDocument {
        await MarkdownParserImpl().parse(text: text, config: config)
    }

    var body: some View {
        Group {
            if let document {
                DocumentView(renderableDocument: document, config: Self.config)
            } else {
                Text(text).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .id(typeSize)
        .task(id: "\(typeSize)\(text)") {
            if let ready = Self.documents.object(forKey: text as NSString)?.value {
                if document != ready { document = ready }
                return
            }
            let parsed = await Self.parse(text, Self.config)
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

    /// Dozens of fonts go into one, and a long answer asks for it in every block.
    private static var configs: [CGFloat: MarkdownRenderConfig] = [:]

    private static var config: MarkdownRenderConfig {
        let size = UIFont.preferredFont(forTextStyle: .body).pointSize
        if let made = configs[size] { return made }
        let made = makeConfig()
        configs[size] = made
        return made
    }

    private static func makeConfig() -> MarkdownRenderConfig {
        let body = fonts(.body)
        let text = Color.primary
        let mono = UIFont.monospacedSystemFont(ofSize: body.normal.pointSize * 0.9, weight: .medium)

        return MarkdownRenderConfig(
            // Fading words in takes twice the work while an answer is being written.
            shouldAnimateText: false,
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
