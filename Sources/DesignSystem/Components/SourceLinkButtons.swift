import SwiftUI
import UIKit

// MARK: - Source Link Buttons

/// Compact actions placed beside the source text field in the same form row.
struct SourceLinkButtons: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 0) {
            Button {
                text = ""
            } label: {
                actionIcon("xmark", enabled: !text.isEmpty)
            }
            .buttonStyle(.plain)
            .disabled(text.isEmpty)
            .accessibilityLabel("Clear")
            .accessibilityIdentifier("source-link.clear")

            Button {
                let clipboard = UIPasteboard.general
                if let value = clipboard.string ?? clipboard.url?.absoluteString {
                    text = value
                }
            } label: {
                actionIcon("doc.on.clipboard")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Paste from Clipboard")
            .accessibilityIdentifier("source-link.paste")
        }
        .fixedSize()
    }

    private func actionIcon(_ symbol: String, enabled: Bool = true) -> some View {
        Image(systemName: symbol)
            .resizable()
            .scaledToFit()
            .fontWeight(.medium)
            .frame(width: 13, height: 13)
            .foregroundStyle(Color.secondary.opacity(enabled ? 1 : 0.4))
            .frame(width: 28, height: 28)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
            .frame(width: 40, height: 44)
            .contentShape(Rectangle())
    }
}

// MARK: - Source Link Row Layout

/// The buttons supply the standard row height; avoid adding form padding to it.
struct SourceLinkRowLayout: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.listRowInsets(.vertical, 0)
        } else {
            content.listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        }
    }
}
