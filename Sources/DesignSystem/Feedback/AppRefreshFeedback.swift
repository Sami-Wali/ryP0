import Foundation
import SwiftUI
import UIKit

// MARK: - App Refresh Feedback

enum AppRefreshFeedback {
    static func perform(_ refresh: () async -> Void) async {
        guard !Task.isCancelled else { return }
        await MainActor.run {
            let feedback = UIImpactFeedbackGenerator(style: .soft)
            feedback.prepare()
            feedback.impactOccurred(intensity: 0.8)
        }
        await refresh()
    }
}
