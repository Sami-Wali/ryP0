import XCTest
import ObjectiveC
import UIKit
import UniformTypeIdentifiers
@testable import ryP0

final class LiveContainerFilePickerCompatibilityTests: XCTestCase {
    private let hosted = LiveContainerSession(homePath: "/private/var/mobile/host")
    private let signedIdentifier = "TEAM123456.com.example.LiveContainer.clone2"

    func testUsesSignedHostBundleIDAndChainsTheOriginalSetterExactlyOnce() {
        let bundleID = Bundle.main.bundleIdentifier
        let configuration = FilePickerConfigurationProbe()
        for _ in 0..<3 {
            XCTAssertTrue(LiveContainerFilePickerCompatibility.install(session: hosted,
                applicationIdentifier: signedIdentifier, configurationClass: FilePickerConfigurationProbe.self))
        }
        configuration.setHostIdentifier("com.ry0.ryP0.admin")
        XCTAssertEqual(configuration.identifiers, ["com.example.LiveContainer.clone2"])
        configuration.setHostIdentifier(nil)
        XCTAssertEqual(configuration.identifiers, Array(repeating: "com.example.LiveContainer.clone2", count: 2))
        XCTAssertEqual(Bundle.main.bundleIdentifier, bundleID)
    }

    func testStandaloneKeepsTheGuestIdentityEvenIfLiveContainerIsInstalled() {
        let configuration = StandaloneFilePickerConfigurationProbe()
        XCTAssertFalse(LiveContainerFilePickerCompatibility.install(
            session: .init(homePath: nil, hostScheme: "livecontainer"),
            applicationIdentifier: signedIdentifier, configurationClass: StandaloneFilePickerConfigurationProbe.self))
        configuration.setHostIdentifier("com.ry0.ryP0")
        XCTAssertEqual(configuration.identifiers, ["com.ry0.ryP0"])
    }

    func testSigningMismatchDetectsAnUnrelatedAppIDOrAnUnexpandedWildcard() {
        let bundleID = "com.ry0.ryP0"
        XCTAssertTrue(LiveContainerFilePickerCompatibility.signingIdentityDoesNotMatchBundle(
            "TEAM123456.com.example.unrelated", bundleID: bundleID))
        XCTAssertTrue(LiveContainerFilePickerCompatibility.signingIdentityDoesNotMatchBundle(
            "TEAM123456.*", bundleID: bundleID))
        XCTAssertFalse(LiveContainerFilePickerCompatibility.signingIdentityDoesNotMatchBundle(
            "TEAM123456.com.ry0.ryP0", bundleID: bundleID))
        XCTAssertFalse(LiveContainerFilePickerCompatibility.signingIdentityDoesNotMatchBundle(nil, bundleID: bundleID))
    }

    func testMissingOrMalformedSignedIdentityLeavesTheSetterUntouched() {
        for identifier: String? in [nil, "", "TEAM123456", ".com.example.host", "TEAM..host", "TEAM.host.", "TEAM.host id", "TEAM.host/id"] {
            XCTAssertFalse(LiveContainerFilePickerCompatibility.install(session: hosted,
                applicationIdentifier: identifier, configurationClass: MissingIdentityConfigurationProbe.self))
        }
        let configuration = MissingIdentityConfigurationProbe()
        configuration.setHostIdentifier("original")
        XCTAssertEqual(configuration.identifiers, ["original"])
    }

    func testUnsupportedRuntimeIsSkippedWithoutInvokingAnIncompatibleMethod() {
        for configurationClass: AnyClass? in [nil, NSObject.self, InvalidFilePickerConfigurationProbe.self] {
            XCTAssertFalse(LiveContainerFilePickerCompatibility.install(session: hosted,
                applicationIdentifier: signedIdentifier, configurationClass: configurationClass))
        }
        let configuration = InvalidFilePickerConfigurationProbe()
        configuration.setHostIdentifier(42)
        XCTAssertEqual(configuration.identifier, 42)
    }

    func testInheritedSetterDoesNotModifyItsSuperclass() {
        XCTAssertTrue(LiveContainerFilePickerCompatibility.install(session: hosted,
            applicationIdentifier: signedIdentifier, configurationClass: InheritedFilePickerConfigurationProbe.self))
        let child = InheritedFilePickerConfigurationProbe()
        child.setHostIdentifier("guest")
        XCTAssertEqual(child.identifiers, ["com.example.LiveContainer.clone2"])
        let parent = FilePickerConfigurationParentProbe()
        parent.setHostIdentifier("parent")
        XCTAssertEqual(parent.identifiers, ["parent"])
    }

    @MainActor func testSystemPickerConfigurationSupportsTheBridgeAndStandalonePreparationDoesNotHookIt() throws {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        let configurationClass: AnyClass = try XCTUnwrap(NSClassFromString("DOCConfiguration"))
        let setter = try XCTUnwrap(class_getInstanceMethod(configurationClass, NSSelectorFromString("setHostIdentifier:")))
        XCTAssertEqual(method_getNumberOfArguments(setter), 3)
        let original = method_getImplementation(setter)
        XCTAssertFalse(LiveContainerSession.current.isHosted)
        LiveContainerFilePickerCompatibility.prepare()
        XCTAssertEqual(method_getImplementation(setter), original)
        XCTAssertFalse(picker.allowsMultipleSelection)
    }
}

private class FilePickerConfigurationParentProbe: NSObject {
    var identifiers: [String?] = []
    @objc dynamic func setHostIdentifier(_ identifier: NSString?) { identifiers.append(identifier as String?) }
}

private final class FilePickerConfigurationProbe: FilePickerConfigurationParentProbe {}
private final class StandaloneFilePickerConfigurationProbe: FilePickerConfigurationParentProbe {}
private final class MissingIdentityConfigurationProbe: FilePickerConfigurationParentProbe {}
private final class InheritedFilePickerConfigurationProbe: FilePickerConfigurationParentProbe {}

private final class InvalidFilePickerConfigurationProbe: NSObject {
    var identifier = 0
    @objc dynamic func setHostIdentifier(_ identifier: Int) { self.identifier = identifier }
}
