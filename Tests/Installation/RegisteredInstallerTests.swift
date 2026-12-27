import XCTest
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
}
