import Foundation
import SwiftUI
import UIKit

// MARK: - Theme Animation Policy

/// The single clock is allowed to run only while its screen can be seen.
enum ThemeAnimationPolicy {
    static func shouldAnimate(reduceMotion: Bool, sceneActive: Bool,
                              tabActive: Bool, isVisible: Bool,
                              fixedPhase: Double? = nil) -> Bool {
        fixedPhase == nil && !reduceMotion && sceneActive && tabActive && isVisible
    }
}
