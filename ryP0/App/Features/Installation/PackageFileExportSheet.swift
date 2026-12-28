import SwiftUI
import UIKit

// MARK: - System package export sheet

struct PackageFileExportSheet: UIViewControllerRepresentable {
    let url: URL
    var completion: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    // MARK: - Document picker presentation

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = PackageFileExport(url: url).makeDocumentPicker()
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {
        context.coordinator.completion = completion
    }

    // MARK: - Document picker completion

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var completion: (() -> Void)?
        init(completion: (() -> Void)?) { self.completion = completion }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion?() }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { completion?() }
    }
}
