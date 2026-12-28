import SwiftUI
import UIKit

// MARK: - System package sharing sheet

struct DownloadedPackageShareSheet: UIViewControllerRepresentable {
    let share: DownloadedPackageShare
    let completion: @MainActor (Error?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        share.makeActivityController(completion: completion)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

