import SwiftUI
import UniformTypeIdentifiers

// MARK: - Library Empty State Card

/// Balance empty states beneath the page controls, leaving more breathing room
/// below them. Only PS3 uses a card background. Larger text keeps its natural
/// height and can scroll normally.
struct LibraryEmptyStateCard<Content: View>: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var theme
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    let minimumHeight: CGFloat
    var liftsAboveCenter = true
    @ViewBuilder var content: Content

    // MARK: - View

    var body: some View {
        EmptyStateCardLayout(minimumHeight: minimumHeight, liftsAboveCenter: liftsAboveCenter) {
            content
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .background {
                    if theme == .ps3 {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(PS3Palette(accent: AppAccent(rawValue: accent) ?? .blue).surface)
                    }
                }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

// MARK: - Empty State Card Layout

private struct EmptyStateCardLayout: Layout {

    // MARK: - Properties

    let minimumHeight: CGFloat
    let liftsAboveCenter: Bool
    private let maximumCardWidth: CGFloat = 420
    private let verticalPadding: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let card = subviews.first else { return .zero }
        let proposedWidth = proposal.width ?? maximumCardWidth
        let rowWidth = proposedWidth.isFinite ? proposedWidth : maximumCardWidth
        let width = min(rowWidth, maximumCardWidth)
        let size = card.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: rowWidth,
                      height: max(minimumHeight, size.height + verticalPadding * 2))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        let width = min(bounds.width, maximumCardWidth)
        let size = card.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let spareHeight = max(0, bounds.height - size.height - verticalPadding * 2)
        // Use one third of the spare space above the card, with a modest cap
        // on the lift so tall screens don't pull it too close to the controls.
        let lift = liftsAboveCenter ? min(56, spareHeight / 6) : 0
        card.place(at: CGPoint(x: bounds.midX, y: bounds.minY + verticalPadding + spareHeight / 2 - lift),
                   anchor: .top, proposal: ProposedViewSize(width: width, height: size.height))
    }
}
