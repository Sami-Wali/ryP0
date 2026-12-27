import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Request Status

extension LibraryFeatureTests {

    // MARK: - Test cases

    @MainActor func testMyRequestsEmptyStateIsCenteredWithoutAListCardPreview() async throws {
        let receiptError = "Request received, but its receipt could not be saved on this device."
        let previews: [(ColorScheme, String?)] = [(.light, nil), (.dark, nil),
                                                (.light, receiptError), (.dark, receiptError)]
        for (scheme, error) in previews {
            let host = UIHostingController(rootView: TabView {
                NavigationStack {
                    MyRequestsList(requests: [], error: error).navigationTitle("My Requests")
                }
                .tabItem { Label("Settings", systemImage: "gearshape") }
            }.environment(\.colorScheme, scheme).tint(.teal))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)
            let window = UIWindow(frame: host.view.frame)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; previous?.makeKeyAndVisible() }
            try await Task.sleep(for: .milliseconds(250))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            let state = error == nil ? "empty" : "empty-error"
            attachment.name = "My Requests centered \(state) state - \(scheme)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/ryp0-my-requests-\(state)-\(scheme).png"))
        }
    }

    func testRequestStatusDoesNotCallApprovalPublicationOrUnknownPending() {
        var request = SavedAppRequest(id: 1, name: "App", category: "Tools", submittedAt: Date(), status: "queued")
        XCTAssertEqual(request.statusLabel, "Approved · Publishing")
        request.status = "imported"
        XCTAssertEqual(request.statusLabel, "Published")
        request.status = "unknown-future-state"
        XCTAssertEqual(request.statusLabel, "Status unavailable")
    }

    func testTrackingUsesOnlyAnOpaqueReceiptInPOSTBody() async throws {
        let receipt = String(repeating: "a", count: 64)
        let session = HTTPStubURLProtocol.session { request in
            XCTAssertEqual(request.url?.path, "/v1/app-requests/status")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertNil(request.url?.query)
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertEqual(try HTTPStubURLProtocol.body(request)["trackingToken"] as? String, receipt)
            return (200, Data("{\"id\":42,\"status\":\"rejected\",\"reason\":\"No public IPA\"}".utf8))
        }
        defer { HTTPStubURLProtocol.release(session) }
        let result = try await AppRequestClient(session: session, baseURL: "https://example.com").status(trackingToken: receipt)
        XCTAssertEqual(result.id, 42)
        XCTAssertEqual(result.status, "rejected")
        XCTAssertEqual(result.reason, "No public IPA")
    }
}
