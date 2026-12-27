import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - SwiftUI test environment

extension View {

    // MARK: - Admin environment injection

    @MainActor @ViewBuilder
    func testAdminEnvironment() -> some View {
        self
    }
}
