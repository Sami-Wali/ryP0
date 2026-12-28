import Foundation
import SwiftUI
import UIKit

// MARK: - App Toolbar Label

/// Keep native toolbar actions and accessibility, with a classic raised button face.
struct AppToolbarLabel: ViewModifier {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var theme
    @ViewBuilder func body(content: Content) -> some View {
        if theme == .ios3 {
            content
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(minWidth: 34, minHeight: 32)
                .background { ClassicButtonSurface() }
        } else {
            content
        }
    }
}

// MARK: - Toolbar Content

extension ToolbarContent {
    @ToolbarContentBuilder
    func appToolbarBackground(_ theme: AppVisualTheme) -> some ToolbarContent {
        if #available(iOS 26.0, *), theme == .ios3 {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}
