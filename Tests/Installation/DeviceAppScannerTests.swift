import XCTest
import Darwin
@testable import ryP0

// MARK: - Device App Scanner Tests

final class DeviceAppScannerTests: XCTestCase {

    // MARK: - Test state

    private var root: URL!

    // MARK: - Fixtures and helpers

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DeviceScanner-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    @discardableResult
    private func app(_ id: String = "com.example.app", name: String = "Example.app", marker: String? = "_TrollStore",
                     validInfo: Bool = true) throws -> URL {
        let container = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let bundle = container.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        if let marker { try Data().write(to: container.appendingPathComponent(marker)) }
        let data = validInfo ? try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": id, "CFBundleDisplayName": "Example", "CFBundleShortVersionString": "1.2",
            "CFBundleVersion": "42", "doUseLCBundleId": true
        ], format: .binary, options: 0) : Data("Invalid metadata".utf8)
        try data.write(to: bundle.appendingPathComponent("Info.plist"))
        return bundle
    }

    // MARK: - Test cases

    func testPermissionGateRunsBeforeFilesystemAccess() {
        let missing = root.appendingPathComponent("missing")
        XCTAssertThrowsError(try DeviceAppScanner.scan(root: missing, hasUnsandboxedEntitlement: false)) { error in
            guard case DeviceAppScanError.permissionRequired = error else {
                return XCTFail("Sandboxed installations must not attempt filesystem discovery: \(error)")
            }
        }
    }

    func testOnlyMarkedStandardTrollStoreBundlesAreRead() throws {
        let bundle = try app()
        try app("com.example.unmarked", marker: nil, validInfo: false)
        try app("com.example.lite", marker: "_TrollStoreLite", validInfo: false)
        try app("com.opa334.TrollStore", name: "TrollStore.app", validInfo: false)
        let result = try DeviceAppScanner.scan(root: root, hasUnsandboxedEntitlement: true)
        XCTAssertEqual(result.apps.count, 1)
        let installed = try XCTUnwrap(result.apps.first)
        XCTAssertEqual(installed.bundleIdentifier, "com.example.app", "Device bundles must ignore LiveContainer identifier rewrites")
        XCTAssertEqual(installed.version, "1.2")
        XCTAssertEqual(installed.buildVersion, "42")
        XCTAssertEqual(installed.bundleURL, bundle.resolvingSymlinksInPath())
        XCTAssertEqual(installed.trackingOrigin, .trollStoreScan)
        XCTAssertTrue(result.warnings.isEmpty, "Unmarked application metadata must never be opened")
    }

    func testMarkerAndBundleSymlinksDoNotEscapeTheirContainer() throws {
        let outside = root.deletingLastPathComponent().appendingPathComponent("Outside-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        let marker = outside.appendingPathComponent("marker")
        try Data().write(to: marker)
        let first = try app(marker: nil)
        try FileManager.default.createSymbolicLink(at: first.deletingLastPathComponent().appendingPathComponent("_TrollStore"),
                                                  withDestinationURL: marker)
        let second = try app("com.example.valid")
        try FileManager.default.createSymbolicLink(at: second.deletingLastPathComponent().appendingPathComponent("Escaped.app"),
                                                  withDestinationURL: outside)
        let result = try DeviceAppScanner.scan(root: root, hasUnsandboxedEntitlement: true)
        XCTAssertEqual(result.apps.map(\.bundleIdentifier), ["com.example.valid"])
        XCTAssertEqual(result.warnings.count, 1)
    }

    func testNoAppsIsValidButAllUnreadableMetadataFails() throws {
        XCTAssertTrue(try DeviceAppScanner.scan(root: root, hasUnsandboxedEntitlement: true).apps.isEmpty)
        try app(validInfo: false)
        XCTAssertThrowsError(try DeviceAppScanner.scan(root: root, hasUnsandboxedEntitlement: true))
    }

    func testDeniedContainerOrMarkedDirectoryFailsInsteadOfReportingSuccessfulEmptyScan() throws {
        guard geteuid() != 0 else { throw XCTSkip("POSIX permission denial cannot be exercised as root") }
        let bundle = try app()
        let container = bundle.deletingLastPathComponent()
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: container.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: container.path)
        XCTAssertThrowsError(try DeviceAppScanner.scan(root: root, hasUnsandboxedEntitlement: true),
                             "A denied marker lookup must not be treated as a missing marker")
        try FileManager.default.setAttributes([.posixPermissions: 0o111], ofItemAtPath: container.path)
        XCTAssertThrowsError(try DeviceAppScanner.scan(root: root, hasUnsandboxedEntitlement: true),
                             "A marked directory that cannot be listed is an incomplete scan")
    }
}
