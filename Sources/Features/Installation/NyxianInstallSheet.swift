import SwiftUI

// MARK: - Nyxian progress sheet

struct NyxianInstallSheet: View {

    // MARK: - Progress and saved-file actions

    @ObservedObject var installation: NyxianInstallation
    @Environment(\.dismiss) private var dismiss
    @State private var export: PackageFileExport?

    var body: some View {
        AppNavigationStack {
            VStack(spacing: 20) {
                Image(systemName: installation.accepted ? "checkmark.circle" : "arrow.down.app")
                    .font(.system(size: 42)).foregroundStyle(.teal)
                Text(installation.name).font(.title2.bold())
                Text(installation.phase).font(.headline)
                if !installation.finished {
                    if !installation.installing, installation.expected > 0 {
                        ProgressView(value: min(Double(installation.received) / Double(installation.expected), 1))
                        Text("\(bytes(installation.received)) / \(bytes(installation.expected)) · \(min(100, Int(Double(installation.received) / Double(installation.expected) * 100)))%")
                            .font(.caption.monospacedDigit())
                    } else {
                        ProgressView()
                        if !installation.installing {
                            Text(bytes(installation.received)).font(.caption.monospacedDigit())
                        }
                    }
                }
                if let message = installation.message {
                    Text(message).font(.subheadline).foregroundStyle(.secondary)
                }
                if installation.finished, let file = installation.file {
                    Button("Save downloaded IPA…", systemImage: "square.and.arrow.up") {
                        export = PackageFileExport(url: file)
                    }
                }
                if !installation.finished, !installation.installing {
                    Button("Cancel download", role: .cancel) { installation.cancelDownload() }
                }
            }
            .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Nyxian")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if installation.finished { Button("Done") { dismiss() } }
            }
        }
        .interactiveDismissDisabled(!installation.finished)
        .onAppear { installation.start() }
        .sheet(item: $export) { PackageFileExportSheet(url: $0.url) }
    }

    // MARK: - Byte formatting

    private func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}
