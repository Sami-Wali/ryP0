import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - Nyxian Runtime

extension RepositoryTests {

    // MARK: - Test cases

    func testNyxianRuntimeMissingFailsSafely() {
        XCTAssertThrowsError(try NyxianRuntime.installPackage(at: "/unused.ipa", workspaceClass: nil)) {
            guard case InstallerError.nyxianRuntimeUnavailable = $0 else { return XCTFail("Wrong error: \($0)") }
        }
    }

    func testNyxianRuntimeChecksSelectorsBeforeCalling() {
        XCTAssertThrowsError(try NyxianRuntime.installPackage(at: "/unused.ipa", workspaceClass: NSObject.self))
        XCTAssertThrowsError(try NyxianRuntime.installPackage(at: "/unused.ipa", workspaceClass: WrongNyxianTestWorkspace.self))
    }

    func testNyxianRuntimeConnectionDeniedDoesNotInstall() {
        NyxianTestWorkspace.instance.connectionAllowed = false
        NyxianTestWorkspace.instance.installedPath = nil
        XCTAssertThrowsError(try NyxianRuntime.installPackage(at: "/unused.ipa", workspaceClass: NyxianTestWorkspace.self)) {
            guard case InstallerError.nyxianConnectionDenied = $0 else { return XCTFail("Wrong error: \($0)") }
        }
        XCTAssertNil(NyxianTestWorkspace.instance.installedPath)
    }

    func testNyxianRuntimeInstallsExactDownloadedPath() throws {
        NyxianTestWorkspace.instance.connectionAllowed = true
        NyxianTestWorkspace.instance.accepted = true
        try NyxianRuntime.installPackage(at: "/staged/App.ipa", workspaceClass: NyxianTestWorkspace.self)
        XCTAssertEqual(NyxianTestWorkspace.instance.installedPath, "/staged/App.ipa")
    }

    func testNyxianRuntimeRejectedIsNotSuccess() {
        NyxianTestWorkspace.instance.connectionAllowed = true
        NyxianTestWorkspace.instance.accepted = false
        XCTAssertThrowsError(try NyxianRuntime.installPackage(at: "/staged/App.ipa", workspaceClass: NyxianTestWorkspace.self)) {
            guard case InstallerError.nyxianRejected = $0 else { return XCTFail("Wrong error: \($0)") }
        }
    }

    func testNyxianDownloadReportsBytesWithoutNetworkRequests() {
        let recorder = NyxianProgressRecorder()
        let download = NyxianDownload { actual, total in
            recorder.record(actual, total)
        }
        let task = URLSession.shared.downloadTask(with: URL(string: "https://example.invalid/app.ipa")!)
        defer { task.cancel() }
        download.urlSession(URLSession.shared, downloadTask: task, didWriteData: 25,
                            totalBytesWritten: 50, totalBytesExpectedToWrite: 100)
        XCTAssertEqual(recorder.value.0, 50)
        XCTAssertEqual(recorder.value.1, 100)
        download.urlSession(URLSession.shared, downloadTask: task, didWriteData: 25,
                            totalBytesWritten: 75, totalBytesExpectedToWrite: -1)
        XCTAssertEqual(recorder.value.0, 75)
        XCTAssertEqual(recorder.value.1, -1)
    }

    func testNyxianDownloadDoesNotFollowInsecureRedirect() {
        let download = NyxianDownload { _, _ in }
        let url = URL(string: "https://example.invalid/app.ipa")!
        let task = URLSession.shared.downloadTask(with: url)
        defer { task.cancel() }
        let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil)!
        download.urlSession(URLSession.shared, task: task, willPerformHTTPRedirection: response,
                            newRequest: URLRequest(url: URL(string: "http://example.invalid/app.ipa")!)) {
            XCTAssertNil($0)
        }
        download.urlSession(URLSession.shared, task: task, willPerformHTTPRedirection: response,
                            newRequest: URLRequest(url: URL(string: "https://cdn.example.invalid/app.ipa")!)) {
            XCTAssertEqual($0?.url?.scheme, "https")
        }
    }

    func testNyxianDownloadAlreadyCancelledNeverStartsNetwork() async {
        let operation = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await NyxianDownload { _, _ in }.fetch(URL(string: "https://example.invalid/app.ipa")!)
        }
        do {
            _ = try await operation.value
            XCTFail("Cancelled download returned success")
        } catch { XCTAssertTrue(error is CancellationError) }
    }
}

// These fixtures exercise only the Objective-C ABI; they never contact Nyxian.

// MARK: - Nyxian Progress Recorder

private final class NyxianProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: (Int64, Int64) = (0, 0)
    var value: (Int64, Int64) {
        lock.lock()
        defer { lock.unlock() }
        return bytes
    }

    // MARK: - Fixtures and helpers

    func record(_ received: Int64, _ expected: Int64) {
        lock.lock()
        bytes = (received, expected)
        lock.unlock()
    }
}

// MARK: - Nyxian Test Workspace

private final class NyxianTestWorkspace: NSObject {
    static let instance = NyxianTestWorkspace()
    var connectionAllowed = true
    var accepted = true
    var installedPath: String?
    @objc class func shared() -> NyxianTestWorkspace { instance }
    @objc func connect() -> Bool { connectionAllowed }
    @objc func installApplicationAtPackagePath(_ path: NSString) -> Bool {
        installedPath = path as String
        return accepted
    }
}

// MARK: - Wrong Nyxian Test Workspace

private final class WrongNyxianTestWorkspace: NSObject {
    @objc class func shared() -> WrongNyxianTestWorkspace { WrongNyxianTestWorkspace() }
    @objc func connect() -> String { "not a BOOL" }
    @objc func installApplicationAtPackagePath(_ path: NSString) -> String { "not a BOOL" }
}
