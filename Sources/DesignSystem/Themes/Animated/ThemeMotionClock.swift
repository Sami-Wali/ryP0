import Foundation
import SwiftUI
import UIKit

// MARK: - Theme Motion Clock

/// One clock belongs to one SwiftUI scene. Its owner controls scene/theme
/// activity; individual pages only sample it, so navigation cannot restart or
/// pause the artwork underneath another page.
@MainActor
final class ThemeMotionClock: ObservableObject {

    // MARK: - Properties

    @Published private(set) var isRunning = false
    private var accumulatedTime: TimeInterval = 0
    private var startedAt: Date?

    func setRunning(_ running: Bool, at date: Date = .now) {
        guard running != isRunning else { return }
        if running {
            startedAt = date
        } else {
            accumulatedTime += elapsed(at: date)
            startedAt = nil
        }
        // Only an activity transition publishes, never an animation frame.
        isRunning = running
    }

    func phase(at date: Date) -> Double {
        (accumulatedTime + elapsed(at: date)) * 0.115
    }

    private func elapsed(at date: Date) -> TimeInterval {
        guard let startedAt else { return 0 }
        let interval = date.timeIntervalSince(startedAt)
        return interval.isFinite ? max(0, interval) : 0
    }
}

// MARK: - Theme Motion Clock Key

private struct ThemeMotionClockKey: EnvironmentKey {
    static let defaultValue: ThemeMotionClock? = nil
}

// MARK: - Environment Values

extension EnvironmentValues {

    // MARK: - Properties

    var themeMotionClock: ThemeMotionClock? {
        get { self[ThemeMotionClockKey.self] }
        set { self[ThemeMotionClockKey.self] = newValue }
    }
}
