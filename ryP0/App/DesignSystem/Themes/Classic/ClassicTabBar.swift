import SwiftUI
import UIKit

// MARK: - Classic Tab Bar

struct ClassicTabBar: View {

    // MARK: - Dependencies and State

    @Binding var selection: AppTab
    var updateCount = 0
    var downloadBadgeCount = 0
    var downloadIsActive = false
    var downloadProgress: Double? = nil
    @Environment(\.locale) private var locale

    // MARK: - View

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                let localizedTitle = tab.title(for: locale)
                appButton { selection = tab } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 23, weight: .semibold))
                            .overlay(alignment: .top) {
                                if tab == .updates && updateCount > 0 {
                                    HStack(spacing: 3) {
                                        Image(systemName: "arrow.up")
                                            .font(.system(size: 7.5, weight: .black))
                                        Text(updateCount > 99 ? "99+" : "\(updateCount)")
                                            .font(.system(size: 10, weight: .heavy).monospacedDigit())
                                    }
                                    .environment(\.layoutDirection, .leftToRight)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background {
                                        Capsule(style: .continuous)
                                            .fill(
                                                LinearGradient(
                                                    colors: [
                                                        Color(red: 0.22, green: 0.68, blue: 1.0),
                                                        ClassicPalette.blue
                                                    ],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                    }
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(.white.opacity(0.65), lineWidth: 1)
                                    }
                                    .shadow(color: ClassicPalette.blue.opacity(0.55), radius: 4, y: 1)
                                    .fixedSize()
                                    .offset(x: 15, y: -7)
                                    .transition(.opacity)
                                    .accessibilityHidden(true)
                                } else if tab == .downloads && downloadBadgeCount > 0 {
                                    HStack(spacing: 3) {
                                        if let downloadProgress, downloadIsActive {
                                            ZStack {
                                                Circle()
                                                    .stroke(.white.opacity(0.32), lineWidth: 1.5)
                                                Circle()
                                                    .trim(from: 0, to: max(0.12, downloadProgress))
                                                    .stroke(
                                                        .white,
                                                        style: StrokeStyle(lineWidth: 1.6, lineCap: .round)
                                                    )
                                                    .rotationEffect(.degrees(-90))
                                            }
                                            .frame(width: 8, height: 8)
                                        } else {
                                            Image(systemName: downloadIsActive ? "arrow.down" : "checkmark")
                                                .font(.system(size: 7.5, weight: .black))
                                        }
                                        Text(downloadBadgeCount > 99 ? "99+" : "\(downloadBadgeCount)")
                                            .font(.system(size: 10, weight: .heavy).monospacedDigit())
                                    }
                                    .environment(\.layoutDirection, .leftToRight)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background {
                                        Capsule(style: .continuous)
                                            .fill(
                                                LinearGradient(
                                                    colors: [
                                                        Color(red: 0.22, green: 0.68, blue: 1.0),
                                                        ClassicPalette.blue
                                                    ],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                    }
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(.white.opacity(0.65), lineWidth: 1)
                                    }
                                    .shadow(color: ClassicPalette.blue.opacity(0.55), radius: 4, y: 1)
                                    .fixedSize()
                                    .offset(x: 15, y: -7)
                                    .transition(.opacity)
                                    .accessibilityHidden(true)
                                }
                            }
                    }
                    .foregroundStyle(selection == tab ? Color(red: 0.30, green: 0.78, blue: 1) : Color(white: 0.72))
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background {
                        if selection == tab {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(.white.opacity(0.12)).padding(.horizontal, 3).padding(.vertical, 3)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localizedTitle)
                .accessibilityValue(
                    tab == .updates && updateCount > 0 ? String(localized: "\(updateCount) updates available", locale: locale)
                        : (tab == .downloads && downloadBadgeCount > 0 ? String(localized: "\(downloadBadgeCount) downloads", locale: locale) : "")
                )
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
                .accessibilityIdentifier("classic.tab.\(tab.rawValue)")
            }
        }
        .background {
            LinearGradient(stops: [
                .init(color: Color(white: 0.30), location: 0),
                .init(color: Color(white: 0.16), location: 0.49),
                .init(color: Color(white: 0.04), location: 0.50),
                .init(color: .black, location: 1)
            ], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.4)).frame(height: 0.5) }
    }
}
