import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Download Fetch Counter

actor DownloadFetchCounter {

    // MARK: - Test state

    private(set) var value = 0

    // MARK: - Fixtures and helpers

    func increment() { value += 1 }
}

// MARK: - Package sharing preview

struct DownloadedPackageSharePreview: View {
    let share: DownloadedPackageShare
    @State private var sharing = true
    var body: some View {
        Color(uiColor: .systemGroupedBackground)
            .sheet(isPresented: $sharing) {
                DownloadedPackageShareSheet(share: share) { _ in sharing = false }
            }
    }
}

// MARK: - Package export preview

struct DownloadedPackageSavePreview: View {
    let export: PackageFileExport
    @State private var saving = true
    var body: some View {
        Color(uiColor: .systemGroupedBackground)
            .sheet(isPresented: $saving) {
                PackageFileExportSheet(url: export.url) { saving = false }
            }
    }
}
