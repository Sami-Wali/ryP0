import SwiftUI

// MARK: - Markdown Text

/// Renders release notes with Foundation's Markdown parser and native, selectable text.
struct AppMarkdownText: View {
    private let blocks: [AppMarkdownBlock]
    private let font: Font

    init(_ markdown: String, font: Font = .body) {
        blocks = AppMarkdownBlock.parse(markdown)
        self.font = font
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks.indices, id: \.self) { index in
                blockView(blocks[index])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func blockView(_ block: AppMarkdownBlock) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if block.listDepth > 0 {
                Text(verbatim: block.listMarker ?? "")
                    .frame(minWidth: 22, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            Text(styledText(block))
                .font(block.isCode ? font.monospaced() : headingFont(block.headingLevel))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(block.isCode ? 12 : 0)
                .background {
                    if block.isCode {
                        RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.06))
                    }
                }
                .accessibilityAddTraits(block.headingLevel == nil ? [] : .isHeader)
        }
        .font(font)
        .padding(.leading, CGFloat(max(0, block.listDepth - 1)) * 18)
        .padding(.leading, block.quoteDepth > 0 ? 12 : 0)
        .overlay(alignment: .leading) {
            if block.quoteDepth > 0 {
                Rectangle().fill(.secondary.opacity(0.4)).frame(width: 3)
            }
        }
    }

    private func headingFont(_ level: Int?) -> Font {
        switch level {
        case 1: .title2.bold()
        case 2: .title3.bold()
        case 3: .headline
        case .some: font.bold()
        case nil: font
        }
    }

    private func styledText(_ block: AppMarkdownBlock) -> AttributedString {
        var text = block.text
        for run in block.text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            text[run.range].font = font.monospaced()
        }
        return text
    }
}

// MARK: - Markdown Blocks

struct AppMarkdownBlock {
    var text: AttributedString
    var headingLevel: Int?
    var listDepth = 0
    var listMarker: String?
    var quoteDepth = 0
    var isCode = false

    static func parse(_ markdown: String) -> [Self] {
        guard let parsed = try? AttributedString(markdown: markdown, options: .init(
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )) else {
            return [Self(text: AttributedString(markdown))]
        }

        var blocks: [Self] = []
        var previousIntent: PresentationIntent?
        var seenListItems: Set<Int> = []

        for run in parsed.runs {
            let intent = run.presentationIntent
            var text = AttributedString(parsed[run.range])
            // Text does not lay out block presentation intents. Keep inline styles and
            // links, then render each paragraph, heading and list item separately.
            text.presentationIntent = nil
            if run.inlinePresentationIntent?.contains(.softBreak) == true {
                text = AttributedString("\n")
            }

            if !blocks.isEmpty, intent == previousIntent {
                blocks[blocks.count - 1].text.append(text)
            } else {
                var block = Self(text: text)
                let components = intent?.components ?? []
                for (index, component) in components.enumerated() {
                    switch component.kind {
                    case .header(level: let level):
                        block.headingLevel = level
                    case .codeBlock:
                        block.isCode = true
                    case .blockQuote:
                        block.quoteDepth += 1
                    case .orderedList, .unorderedList:
                        block.listDepth += 1
                    case .listItem(ordinal: let ordinal):
                        // Only the innermost item supplies a marker; continuation
                        // paragraphs align with its text without repeating the bullet.
                        if !components[..<index].contains(where: {
                            if case .listItem = $0.kind { return true }
                            return false
                        }), seenListItems.insert(component.identity).inserted {
                            let ordered = components.dropFirst(index + 1).first.map {
                                if case .orderedList = $0.kind { return true }
                                return false
                            } ?? false
                            block.listMarker = ordered ? "\(ordinal)." : "•"
                        }
                    default:
                        break
                    }
                }
                blocks.append(block)
            }
            previousIntent = intent
        }
        return blocks
    }
}
