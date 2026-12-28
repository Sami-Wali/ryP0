import XCTest
import UIKit
@testable import ryP0

final class RegisteredInstallerTests: XCTestCase {
    func testRegistrationAndEncodedHandoff() throws {
        let url = try XCTUnwrap(URL(string: "ryp0://installer-register?v=1&id=com.example.installer&name=Example%20Installer&formats=ipa,tipa"))
        let installer = try XCTUnwrap(RegisteredInstaller.registration(from: url, scheme: "ryp0"))
        XCTAssertEqual(installer.name, "Example Installer")
        let package = "https://example.com/a.ipa?x=1&y=%20"
        let link = try XCTUnwrap(installer.installURL(package: package, format: "ipa"))
        XCTAssertEqual(link.scheme, "com.example.installer")
        XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value, package)
    }

    func testRejectsUnknownVersionsDuplicatesUnsafeSchemesAndCredentials() throws {
        for query in [
            "v=2&id=com.example.installer&name=Example&formats=ipa",
            "v=1&id=tel&name=Example&formats=ipa",
            "v=1&id=com.ry0.ryp0.admin&name=Example&formats=ipa",
            "v=1&id=com.example.installer&name=Example&formats=zip",
            "v=1&id=com.example.installer&name=Example&formats=ipa&id=com.other.installer"
        ] {
            let u = try XCTUnwrap(URL(string: "ryp0://installer-register?" + query))
            XCTAssertNil(RegisteredInstaller.registration(from: u, scheme: "ryp0"))
        }
        let installer = try XCTUnwrap(RegisteredInstaller(id: "com.example.installer", name: "Example", formats: ["ipa"]))
        XCTAssertNil(installer.installURL(package: "http://example.com/a.ipa", format: "ipa"))
        XCTAssertNil(installer.installURL(package: "https://user:password@example.com/a.ipa", format: "ipa"))
        XCTAssertNil(installer.installURL(package: "https://example.com/a.tipa", format: "tipa"))
    }

    @MainActor func testConsentPersistenceAndDisconnect() throws {
        let suite = "ryp0.installer.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = RegisteredInstallerStore(defaults: defaults)
        let url = try XCTUnwrap(URL(string: "ryp0://installer-register?v=1&id=com.example.installer&name=Example&formats=ipa"))
        XCTAssertTrue(store.receive(url, scheme: "ryp0"))
        let proposed = try XCTUnwrap(store.pending)
        XCTAssertTrue(store.installers.isEmpty)
        store.dismiss()
        XCTAssertTrue(RegisteredInstallerStore(defaults: defaults).installers.isEmpty)
        XCTAssertTrue(store.receive(url, scheme: "ryp0"))
        store.approve(proposed)
        XCTAssertEqual(RegisteredInstallerStore(defaults: defaults).installers, [proposed])
        XCTAssertTrue(store.receive(url, scheme: "ryp0"))
        XCTAssertNil(store.pending)
        store.remove(proposed)
        XCTAssertTrue(RegisteredInstallerStore(defaults: defaults).installers.isEmpty)
    }

    @MainActor func testQueuedRequestsSurviveRestartAndRequireMatchingConsent() throws {
        let suite = "ryp0.installer.queue." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = try XCTUnwrap(URL(string: "ryp0://installer-register?v=1&id=com.example.alpha&name=Alpha&formats=ipa"))
        let b = try XCTUnwrap(URL(string: "ryp0://installer-register?v=1&id=org.example.beta&name=Beta&formats=tipa"))
        let store = RegisteredInstallerStore(defaults: defaults)
        XCTAssertTrue(store.receive(a, scheme: "ryp0"))
        XCTAssertTrue(store.receive(b, scheme: "ryp0"))
        XCTAssertTrue(store.receive(a, scheme: "ryp0"))
        XCTAssertEqual(store.state.requests.count, 2)
        let restarted = RegisteredInstallerStore(defaults: defaults)
        let first = try XCTUnwrap(restarted.pending)
        let second = try XCTUnwrap(restarted.state.requests.last)
        restarted.approve(second) // out of order is not consent
        XCTAssertTrue(restarted.installers.isEmpty)
        restarted.dismiss(first)
        XCTAssertEqual(restarted.pending, second)
        restarted.approve(second)
        XCTAssertEqual(restarted.compatible(format: .tipa), [second])
        XCTAssertTrue(restarted.compatible(format: .ipa).isEmpty)
        XCTAssertNil(restarted.pending)
        XCTAssertEqual(RegisteredInstallerStore(defaults: defaults).installers, [second])
        let changed = try XCTUnwrap(URL(string: "ryp0://installer-register?v=1&id=org.example.beta&name=Changed&formats=ipa"))
        XCTAssertTrue(restarted.receive(changed, scheme: "ryp0"))
        XCTAssertEqual(restarted.installers, [second])
        restarted.dismiss()
        XCTAssertEqual(restarted.installers, [second])
        restarted.remove(second)
        XCTAssertEqual(restarted.disconnected, [second])
        XCTAssertTrue(restarted.receive(b, scheme: "ryp0"))
        XCTAssertEqual(restarted.pending, second)
        XCTAssertTrue(restarted.installers.isEmpty)
        restarted.approve(second)
        XCTAssertTrue(restarted.disconnected.isEmpty)
    }

    @MainActor func testTwoProvidersHandoffAndMissingProvider() async throws {
        let suite = "ryp0.installer.handoff." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = RegisteredInstallerStore(defaults: defaults)
        let package = "https://example.com/a.ipa?sig=a%2Bb%3Dc&raw=x+y&text=%2520#fragment"
        let app = try JSONDecoder().decode(RepositoryApp.self, from: JSONSerialization.data(withJSONObject:
            ["name":"Test","bundleIdentifier":"com.example.app","developerName":"Test","iconURL":"",
             "versions":[["version":"1.0","date":"2026-10-10","size":100,"downloadURL":package]]]))
        let version = try XCTUnwrap(app.versions.first)
        for (id, name) in [("com.example.alpha","Alpha"),("org.example.beta","Beta")] {
            let url = try XCTUnwrap(URL(string: "ryp0://installer-register?v=1&id=\(id)&name=\(name)&formats=ipa"))
            XCTAssertTrue(store.receive(url, scheme: "ryp0"))
            let provider = try XCTUnwrap(store.pending)
            store.approve(provider)
            try await store.handoff(version, of: app, to: provider) { link in
                XCTAssertEqual(link.scheme, id)
                XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value, package)
                return true
            }
            do {
                try await store.handoff(version, of: app, to: provider) { _ in false }
                XCTFail("Missing app must report an error")
            } catch InstallerError.appUnavailable(let actual) {
                XCTAssertEqual(actual, name)
            }
        }
    }

    @MainActor func testPresenterWaitsForExistingAlertAndUsesPresentedSheet() async throws {
        guard UIApplication.shared.applicationState == .active,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .first(where: { $0.activationState == .foregroundActive })
        else { throw XCTSkip("Requires an active iOS simulator scene") }
        let suite = "ryp0.installer.presentation." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = RegisteredInstallerStore(defaults: defaults)
        let router = InstallerRegistrationRouter(store: store, schemeOverride: "ryp0")
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer {
            while let pending = store.pending { store.dismiss(pending) }
            root.dismiss(animated: false)
            window.isHidden = true
            previous?.makeKeyAndVisible()
            defaults.removePersistentDomain(forName: suite)
        }
        let sheet = UIViewController()
        sheet.modalPresentationStyle = .formSheet
        root.present(sheet, animated: false)
        try await Task.sleep(for: .milliseconds(300))
        let blocker = UIAlertController(title: "Existing alert", message: nil, preferredStyle: .alert)
        blocker.addAction(UIAlertAction(title: "OK", style: .cancel))
        sheet.present(blocker, animated: false)
        try await Task.sleep(for: .milliseconds(300))
        let a = try XCTUnwrap(URL(string: "ryp0://installer-register?v=1&id=com.example.alpha&name=Alpha&formats=ipa"))
        let b = try XCTUnwrap(URL(string: "ryp0://installer-register?v=1&id=org.example.beta&name=Beta&formats=ipa,tipa"))
        XCTAssertTrue(router.receive(a))
        XCTAssertTrue(router.receive(b))
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(store.state.requests.count, 2)
        XCTAssertTrue(store.installers.isEmpty)
        XCTAssertTrue(sheet.presentedViewController === blocker)
        blocker.dismiss(animated: false)
        var prompt: UIAlertController?
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(150))
            if let current = sheet.presentedViewController as? UIAlertController, current !== blocker {
                prompt = current
                break
            }
        }
        let dialog = try XCTUnwrap(prompt)
        XCTAssertTrue(dialog.message?.contains("com.example.alpha") == true)
        XCTAssertTrue(dialog.message?.contains("IPA") == true)
        XCTAssertEqual(dialog.actions.count, 2)
        XCTAssertTrue(store.installers.isEmpty)
        // No simulated approval: verify that an interrupted presentation
        // keeps both requests queued for subsequent explicit user consent.
        dialog.dismiss(animated: false)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(store.state.requests.count, 2)
    }
}
