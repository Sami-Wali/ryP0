import ActivityKit
import SwiftUI
import XCTest
@testable import ryP0

// MARK: - Download Test Probe

private final class DownloadTestProbe: @unchecked Sendable {

    // MARK: - Test state

    private let lock = NSLock()
    private var callCount = 0, activeCount = 0, maximumCount = 0
    private var bytes: Int64 = 0, total: Int64 = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return callCount }
    var active: Int { lock.lock(); defer { lock.unlock() }; return activeCount }
    var maximumActive: Int { lock.lock(); defer { lock.unlock() }; return maximumCount }
    var received: Int64 { lock.lock(); defer { lock.unlock() }; return bytes }
    var expected: Int64 { lock.lock(); defer { lock.unlock() }; return total }

    // MARK: - Fixtures and helpers

    func begin() { lock.lock(); defer { lock.unlock() }; callCount += 1; activeCount += 1; maximumCount = max(maximumCount, activeCount) }
    func end() { lock.lock(); defer { lock.unlock() }; activeCount -= 1 }
    func progress(_ received: Int64, _ expected: Int64) { lock.lock(); defer { lock.unlock() }; bytes = received; total = expected }
}

// MARK: - Streaming Download HTTPStub

private final class StreamingDownloadHTTPStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handlers: [String: (StreamingDownloadHTTPStub) -> Void] = [:]
    static func register(host: String, handler: @escaping (StreamingDownloadHTTPStub) -> Void) {
        lock.lock(); defer { lock.unlock() }; handlers[host] = handler
    }
    static func unregister(host: String) { lock.lock(); defer { lock.unlock() }; handlers[host] = nil }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host?.hasSuffix(".download.test") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handlers[request.url?.host ?? ""]
        Self.lock.unlock()
        if let handler { handler(self) }
        else { client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable)) }
    }
    override func stopLoading() {}
    func respond(status: Int, chunks: [Data], finish: Bool = true) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in chunks { client?.urlProtocol(self, didLoad: chunk) }
        if finish { client?.urlProtocolDidFinishLoading(self) }
    }
}

// MARK: - Controlled Download Stream

private final class ControlledDownloadStream: @unchecked Sendable {
    private let lock = NSLock()
    private var current: StreamingDownloadHTTPStub?
    private var requests = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return requests }
    func begin(_ stub: StreamingDownloadHTTPStub, prefix: Data) {
        lock.lock(); current = stub; requests += 1; lock.unlock()
        stub.respond(status: 200, chunks: [prefix], finish: false)
    }
    func finish(with suffix: Data) {
        lock.lock(); let stub = current; lock.unlock()
        guard let stub else { return }
        stub.client?.urlProtocol(stub, didLoad: suffix)
        stub.client?.urlProtocolDidFinishLoading(stub)
    }
}

@MainActor

// MARK: - Test Background Downloads

private final class TestBackgroundDownloads: BackgroundDownloading {
    var onProgress: ((BackgroundDownloadIdentity, Int64, Int64) -> Void)?
    var onFinished: ((BackgroundDownloadIdentity, URL, URLResponse?) -> Void)?
    var onFailure: ((BackgroundDownloadIdentity, Error) -> Void)?
    var onEventsFinished: (() async -> Void)?
    var snapshots: [BackgroundTransfer] = []
    var starts: [(URL, BackgroundDownloadIdentity)] = []
    var cancellations: [BackgroundDownloadIdentity] = []
    var pauses: [BackgroundDownloadIdentity] = []
    var resumes: [BackgroundDownloadIdentity] = []
    var reflectStartedTransfers = false
    var cancelledTasks: [Int] = []
    var restores = 0
    func transfers() async -> [BackgroundTransfer] { restores += 1; return snapshots }
    func start(_ url: URL, identity: BackgroundDownloadIdentity) {
        starts.append((url, identity))
        if reflectStartedTransfers {
            snapshots.append(BackgroundTransfer(taskID: starts.count, identity: identity, url: url, received: 0, expected: 0))
        }
    }
    func cancel(_ identity: BackgroundDownloadIdentity) {
        cancellations.append(identity)
        // Existing restoration fixtures keep cancelled OS tasks visible until
        // reconciliation; the opt-in live driver completes cancellation here.
        if reflectStartedTransfers { snapshots.removeAll { $0.identity == identity } }
    }
    func cancel(taskID: Int) { cancelledTasks.append(taskID); snapshots.removeAll { $0.taskID == taskID } }
    func pause(_ identity: BackgroundDownloadIdentity) {
        if snapshots.contains(where: { $0.identity == identity && !$0.isSuspended }) { pauses.append(identity) }
        setSuspended(true, identity: identity)
    }
    func resume(_ identity: BackgroundDownloadIdentity) {
        if snapshots.contains(where: { $0.identity == identity && $0.isSuspended }) { resumes.append(identity) }
        setSuspended(false, identity: identity)
    }
    private func setSuspended(_ suspended: Bool, identity: BackgroundDownloadIdentity) {
        snapshots = snapshots.map { transfer in
            guard transfer.identity == identity else { return transfer }
            return BackgroundTransfer(taskID: transfer.taskID, identity: transfer.identity, url: transfer.url,
                                      received: transfer.received, expected: transfer.expected, isSuspended: suspended)
        }
    }
}

@MainActor

// MARK: - Test Download Activities

private final class TestDownloadActivities: DownloadActivityManaging {
    var changes: [DownloadRecord] = []
    var removed: [UUID] = []
    var reconciliations = 0
    var flushStarted = false
    var flushGate: CheckedContinuation<Void, Never>?
    var holdFlush = false
    func recordChanged(_ record: DownloadRecord) { changes.append(record) }
    func remove(_ id: UUID) { removed.append(id) }
    func reconcile(_ records: [DownloadRecord]) { reconciliations += 1 }
    func flush() async {
        flushStarted = true
        if holdFlush { await withCheckedContinuation { flushGate = $0 } }
    }
}

// MARK: - Background Download Tests

@MainActor
private final class TestDownloadExecution: DownloadBackgroundExecuting {
    var isActive = false
    var onExpiration: (() -> Void)?
    var grantsExecution = true
    var starts = 0
    var updates: [(received: Int64, expected: Int64)] = []
    var completions: [Bool] = []
    func begin(name: String) -> Bool {
        starts += 1
        isActive = grantsExecution
        return isActive
    }
    func update(received: Int64, expected: Int64, name: String) {
        updates.append((received, expected))
    }
    func finish(success: Bool) { isActive = false; completions.append(success) }
    func expire() { isActive = false; onExpiration?() }
}

private actor DownloadFetchGate {
    private var pending: [CheckedContinuation<Void, Never>] = []
    func wait() async { await withCheckedContinuation { pending.append($0) } }
    func release() {
        let pending = pending
        self.pending.removeAll()
        for continuation in pending { continuation.resume() }
    }
}

final class BackgroundDownloadTests: XCTestCase {

    @MainActor func testCombinedProgressDoesNotOverflowOnLargeReportedSizes() async throws {
        let driver = TestBackgroundDownloads()
        let store = DownloadStore(directory: try directory(), background: driver)
        store.enqueue(name: "First", url: "https://example.com/first.ipa")
        store.enqueue(name: "Second", url: "https://example.com/second.ipa")
        try await eventually { driver.starts.count == 2 }

        for (_, identity) in driver.starts {
            driver.onProgress?(identity, .max / 2, .max)
        }

        XCTAssertTrue(store.records.allSatisfy { $0.expected == Int64.max })
        XCTAssertEqual(try XCTUnwrap(store.activeDownloadProgress), 0.5, accuracy: 0.0001)
    }

    @MainActor func testBundleChangeDoesNotReuseSavedIPAAtTheSameVersionAndURL() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        var older = record(phase: .completed, attempt: nil)
        older.ipaBundleIdentifier = "org.example.old"
        older.filename = older.id.uuidString + ".ipa"
        try Data([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]).write(to: folder.appendingPathComponent(older.filename!))
        try JSONEncoder().encode([older]).write(to: folder.appendingPathComponent("history.json"))
        let store = DownloadStore(directory: folder, background: driver)
        try await eventually { driver.restores > 0 }
        let update = store.enqueue(name: older.name, appID: older.appID, source: older.source,
            version: older.version, channel: older.channel, ipaBundleIdentifier: "org.example.new", url: older.remoteURL)
        XCTAssertNotEqual(update, older.id)
        XCTAssertEqual(store.enqueue(name: older.name, appID: older.appID, source: older.source,
            version: older.version, channel: older.channel, ipaBundleIdentifier: "org.example.new", url: older.remoteURL), update)
        let saved = try JSONDecoder().decode([DownloadRecord].self,
            from: Data(contentsOf: folder.appendingPathComponent("history.json")))
        XCTAssertEqual(Set(saved.compactMap(\.ipaBundleIdentifier)), ["org.example.old", "org.example.new"])
        let legacy = try JSONDecoder().decode(DownloadRecord.self, from: JSONEncoder().encode(record()))
        XCTAssertNil(legacy.ipaBundleIdentifier)
    }

    // MARK: - Test cases

    @MainActor func testBuildUpdateDoesNotReuseSavedOlderIPAAtTheSameURL() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        var older = record(phase: .completed, attempt: nil)
        older.buildVersion = "9"
        older.filename = older.id.uuidString + ".ipa"
        try Data([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]).write(to: folder.appendingPathComponent(older.filename!))
        try JSONEncoder().encode([older]).write(to: folder.appendingPathComponent("history.json"))
        let store = DownloadStore(directory: folder, background: driver)
        try await eventually { driver.restores > 0 }
        let update = store.enqueue(name: older.name, appID: older.appID, source: older.source,
            version: older.version, buildVersion: "10", channel: older.channel, url: older.remoteURL)
        XCTAssertNotEqual(update, older.id, "A changed build must download its own IPA even at a reused URL")
        XCTAssertEqual(store.enqueue(name: older.name, appID: older.appID, source: older.source,
            version: older.version, buildVersion: "10", channel: older.channel, url: older.remoteURL), update)
        try await eventually { driver.starts.count == 1 }
        XCTAssertEqual(store.records.first(where: { $0.id == update })?.displayVersion, "1.0 (10)")
        let saved = try JSONDecoder().decode([DownloadRecord].self, from: Data(contentsOf: folder.appendingPathComponent("history.json")))
        XCTAssertEqual(Set(saved.compactMap(\.buildVersion)), ["9", "10"])
        let legacy = try JSONDecoder().decode(DownloadRecord.self, from: JSONEncoder().encode(record()))
        XCTAssertNil(legacy.buildVersion, "Existing history without build metadata must still decode")
    }

    // MARK: - Fixtures and helpers

    @MainActor private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    @MainActor private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<2000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("Background callback did not arrive")
    }

    private func gatedFetch(in folder: URL, probe: DownloadTestProbe, gate: DownloadFetchGate) -> DownloadStore.Fetch {
        { url, progress in
            probe.begin(); defer { probe.end() }
            progress(8, 16)
            await gate.wait()
            try Task.checkCancellation()
            let file = folder.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    // MARK: - Test cases

    @MainActor func testCompatibilityDownloadContinuesAndCompletesAfterLeavingAppWithExecutionGrant() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), probe = DownloadTestProbe()
        let execution = TestDownloadExecution(), activities = TestDownloadActivities(), gate = DownloadFetchGate()
        let store = DownloadStore(directory: folder, fetch: gatedFetch(in: folder, probe: probe, gate: gate),
            background: driver, activities: activities, execution: execution)
        let waiter = Task { try await store.download(url: "https://example.com/app.ipa", name: "App", progress: { _, _ in }) }
        try await eventually { driver.starts.count == 1 }
        let original = driver.starts[0].1
        driver.onFailure?(original, URLError(.unknown))
        try await eventually { probe.calls == 1 && store.records.first?.received == 8 }
        let attempt = store.records.first?.attemptID
        XCTAssertTrue(execution.isActive)
        XCTAssertEqual(execution.starts, 1)
        XCTAssertTrue(activities.removed.contains(original.recordID))
        let changes = activities.changes.count

        store.applicationDidEnterBackground()
        XCTAssertEqual(store.records.first?.phase, .downloading)
        XCTAssertEqual(store.records.first?.received, 8)
        XCTAssertEqual(store.records.first?.attemptID, attempt)
        await gate.release()
        let file = try await waiter.value
        XCTAssertEqual(try Data(contentsOf: file).count, 8)
        XCTAssertEqual(store.records.first?.phase, .completed)
        XCTAssertEqual(execution.completions, [true])
        XCTAssertFalse(execution.isActive)
        XCTAssertEqual(execution.updates.last?.received, 8)
        XCTAssertEqual(execution.updates.last?.expected, 8)
        XCTAssertEqual(activities.changes.count, changes, "The system activity replaces the custom one during continued execution")
        XCTAssertEqual(probe.calls, 1)
    }

    @MainActor func testUnavailableExecutionGrantPausesAndResumesSameCompatibilityAttempt() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), probe = DownloadTestProbe()
        let execution = TestDownloadExecution(), gate = DownloadFetchGate()
        execution.grantsExecution = false
        let store = DownloadStore(directory: folder, fetch: gatedFetch(in: folder, probe: probe, gate: gate),
            background: driver, execution: execution)
        let id = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        driver.onFailure?(driver.starts[0].1, URLError(.unknown))
        try await eventually { probe.calls == 1 && store.records.first?.received == 8 }
        let attempt = store.records.first?.attemptID
        store.applicationDidEnterBackground()
        XCTAssertEqual(store.records.first?.phase, .paused)
        XCTAssertEqual(store.records.first?.received, 8)
        XCTAssertFalse(execution.isActive)
        store.applicationDidBecomeActive()
        XCTAssertEqual(store.records.first?.id, id)
        XCTAssertEqual(store.records.first?.phase, .downloading)
        XCTAssertEqual(store.records.first?.attemptID, attempt)
        await gate.release()
        try await eventually { store.records.first?.phase == .completed }
        XCTAssertEqual(probe.calls, 1)
        XCTAssertTrue(execution.completions.isEmpty)
    }

    @MainActor func testExpiredExecutionPreservesCompatibilityProgressAndReacquiresOnReturn() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), probe = DownloadTestProbe()
        let execution = TestDownloadExecution(), activities = TestDownloadActivities(), gate = DownloadFetchGate()
        let store = DownloadStore(directory: folder, fetch: gatedFetch(in: folder, probe: probe, gate: gate),
            background: driver, activities: activities, execution: execution)
        _ = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        driver.onFailure?(driver.starts[0].1, URLError(.unknown))
        try await eventually { probe.calls == 1 && store.records.first?.received == 8 }
        let attempt = store.records.first?.attemptID, changes = activities.changes.count
        store.applicationDidEnterBackground()
        execution.expire()
        XCTAssertEqual(store.records.first?.phase, .paused)
        XCTAssertEqual(store.records.first?.received, 8)
        XCTAssertEqual(store.records.first?.expected, 16)
        XCTAssertEqual(activities.changes.count, changes, "Do not recreate an activity after the system task is stopped")
        store.applicationDidBecomeActive()
        XCTAssertTrue(execution.isActive)
        XCTAssertEqual(execution.starts, 2)
        XCTAssertEqual(store.records.first?.phase, .downloading)
        XCTAssertEqual(store.records.first?.attemptID, attempt)
        await gate.release()
        try await eventually { store.records.first?.phase == .completed }
        XCTAssertEqual(probe.calls, 1)
        XCTAssertEqual(execution.completions, [true])
    }

    @MainActor func testContinuedExecutionDrainsCompatibilityQueueWhileAppRemainsBackgrounded() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), probe = DownloadTestProbe()
        let execution = TestDownloadExecution(), gate = DownloadFetchGate()
        let store = DownloadStore(directory: folder, fetch: gatedFetch(in: folder, probe: probe, gate: gate),
            background: driver, execution: execution)
        for i in 0..<3 { store.enqueue(name: "App \(i)", url: "https://example.com/app\(i).ipa") }
        try await eventually { driver.starts.count == 3 }
        for (_, identity) in driver.starts.prefix(2) { driver.onFailure?(identity, URLError(.unknown)) }
        try await eventually { probe.calls == 2 }
        store.applicationDidEnterBackground()
        // A later service failure must join the granted queue, even when the
        // user has already left the app and both compatibility slots are busy.
        driver.onFailure?(driver.starts[2].1, URLError(.unknown))
        XCTAssertEqual(store.records.filter { $0.phase == .queued }.count, 1)
        await gate.release()
        try await eventually { probe.calls == 3 }
        XCTAssertTrue(execution.isActive)
        XCTAssertTrue(execution.completions.isEmpty)
        await gate.release()
        try await eventually { store.records.allSatisfy { $0.phase == .completed } }
        XCTAssertEqual(probe.maximumActive, 2)
        XCTAssertEqual(execution.starts, 1)
        XCTAssertEqual(execution.completions, [true])
    }

    @MainActor func testCancelContinuedCompatibilityDownloadReleasesExecutionAndIgnoresLateCallbacks() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), probe = DownloadTestProbe()
        let execution = TestDownloadExecution(), gate = DownloadFetchGate()
        let store = DownloadStore(directory: folder, fetch: gatedFetch(in: folder, probe: probe, gate: gate),
            background: driver, execution: execution)
        let id = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        let original = driver.starts[0].1
        driver.onFailure?(original, URLError(.unknown))
        try await eventually { probe.calls == 1 }
        store.applicationDidEnterBackground()
        store.cancel(id)
        XCTAssertFalse(execution.isActive)
        XCTAssertEqual(execution.completions, [false])
        await gate.release()
        try await eventually { probe.active == 0 }
        driver.onProgress?(original, 999, 999)
        driver.onFinished?(original, try ipa(in: folder), response())
        XCTAssertEqual(store.records.first?.phase, .cancelled)
        XCTAssertNil(store.file(for: try XCTUnwrap(store.records.first)))
        XCTAssertEqual(execution.completions, [false])
    }

    @MainActor func testBackgroundLifecyclePausesAndResumesTheSameAttemptAndProgressOnlyOnce() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), activities = TestDownloadActivities()
        let execution = TestDownloadExecution()
        driver.reflectStartedTransfers = true
        let store = DownloadStore(directory: folder, background: driver, activities: activities, execution: execution)
        let id = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        let identity = driver.starts[0].1
        driver.onProgress?(identity, 32, 80)
        driver.snapshots = [BackgroundTransfer(taskID: 1, identity: identity,
                                               url: URL(string: "https://example.com/app.ipa"), received: 32, expected: 80)]

        store.applicationDidEnterBackground()
        XCTAssertEqual(store.records.first?.id, id)
        XCTAssertEqual(store.records.first?.phase, .downloading, "Background downloads must NOT auto-pause on backgrounding.")
        XCTAssertEqual(store.records.first?.attemptID, identity.attemptID)
        XCTAssertEqual(store.records.first?.received, 32)
        XCTAssertEqual(store.records.first?.expected, 80)
        XCTAssertTrue(driver.pauses.isEmpty, "Background transfer must continue running in the background.")
        XCTAssertEqual(execution.starts, 0, "System-owned transfers do not need in-process execution")
        XCTAssertEqual(activities.changes.last?.phase, .downloading)
        let disk = try JSONDecoder().decode([DownloadRecord].self,
            from: Data(contentsOf: folder.appendingPathComponent("history.json")))
        XCTAssertEqual(disk.first?.phase, .downloading)
        XCTAssertEqual(disk.first?.attemptID, identity.attemptID)
        XCTAssertEqual(disk.first?.received, 32)
        store.applicationDidEnterBackground()
        XCTAssertTrue(driver.pauses.isEmpty)

        store.applicationDidBecomeActive()
        XCTAssertEqual(store.records.first?.phase, .downloading)
        await store.refreshBackgroundTransfers()
        store.applicationDidBecomeActive()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(driver.starts.count, 1)
        XCTAssertEqual(store.records.first?.attemptID, identity.attemptID)
        XCTAssertEqual(store.records.first?.received, 32)
        XCTAssertEqual(store.records.first?.expected, 80)
        XCTAssertTrue(driver.cancellations.isEmpty)
    }

    @MainActor func testDownloadsEnqueuedWhileBackgroundedWaitWithoutStartingUntilActive() async throws {
        let driver = TestBackgroundDownloads()
        driver.reflectStartedTransfers = true
        let store = DownloadStore(directory: try directory(), background: driver)
        try await eventually { driver.restores == 1 }
        store.applicationDidEnterBackground()
        let id = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        XCTAssertEqual(store.records.first?.id, id)
        XCTAssertTrue(store.records.first?.phase.isActive == true)
        XCTAssertEqual(store.enqueue(name: "App", url: "https://example.com/app.ipa"), id,
                       "A pending backgrounded download must not be enqueued twice.")

        store.applicationDidBecomeActive()
        try await eventually { driver.starts.count == 1 }
        XCTAssertEqual(store.records.count, 1)
        XCTAssertEqual(store.records.first?.id, id)
        XCTAssertEqual(store.records.first?.phase, .downloading)
        XCTAssertEqual(store.records.first?.attemptID, driver.starts.first?.1.attemptID)
    }

    @MainActor func testCancellationWhilePausedPreventsResumeAndIgnoresLateCompletion() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        driver.reflectStartedTransfers = true
        var sounds: [ButtonSound.Cue] = []
        let store = DownloadStore(directory: folder, background: driver, sound: { sounds.append($0) })
        let id = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        let identity = driver.starts[0].1
        store.applicationDidEnterBackground()
        XCTAssertEqual(store.records.first?.phase, .downloading)
        store.cancel(id)
        XCTAssertEqual(store.records.first?.phase, .cancelled)
        XCTAssertEqual(driver.cancellations, [identity])

        store.applicationDidBecomeActive()
        driver.onProgress?(identity, 100, 100)
        driver.onFinished?(identity, try ipa(in: folder), response())
        driver.onFailure?(identity, URLError(.unknown))
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(driver.resumes.isEmpty)
        XCTAssertEqual(sounds, [.downloadStarted])
        XCTAssertEqual(driver.starts.count, 1)
        XCTAssertEqual(store.records.first?.phase, .cancelled)
        XCTAssertEqual(store.records.first?.received, 0)
        XCTAssertNil(store.file(for: try XCTUnwrap(store.records.first)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(id.uuidString + ".ipa").path))
    }

    @MainActor func testDownloadWaiterStaysPendingWhilePausedAndCompletesItsOriginalAttemptAfterResume() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        driver.reflectStartedTransfers = true
        let store = DownloadStore(directory: folder, background: driver)
        var resolved = false
        let waiter = Task {
            defer { resolved = true }
            return try await store.download(url: "https://example.com/app.ipa", name: "App", progress: { _, _ in })
        }
        defer { waiter.cancel() }
        try await eventually { driver.starts.count == 1 }
        let identity = driver.starts[0].1
        store.applicationDidEnterBackground()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(resolved, "Lifecycle suspension must preserve the pending download operation.")
        XCTAssertEqual(store.records.first?.phase, .downloading)
        XCTAssertEqual(store.records.first?.attemptID, identity.attemptID)

        store.applicationDidBecomeActive()
        await store.refreshBackgroundTransfers()
        driver.onFinished?(identity, try ipa(in: folder), response())
        let file = try await waiter.value
        XCTAssertTrue(resolved)
        XCTAssertEqual(store.records.first?.phase, .completed)
        XCTAssertEqual(store.records.first?.attemptID, identity.attemptID)
        XCTAssertEqual(file, store.records.first.flatMap { store.file(for: $0) })
        XCTAssertEqual(driver.starts.count, 1)
    }

    @MainActor func testRestoredPausedSystemTaskResumesWithoutCreatingAnotherTask() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        var saved = record(phase: .paused)
        saved.transport = .background
        saved.received = 16
        saved.expected = 80
        let identity = BackgroundDownloadIdentity(recordID: saved.id, attemptID: try XCTUnwrap(saved.attemptID))
        try JSONEncoder().encode([saved]).write(to: folder.appendingPathComponent("history.json"))
        driver.snapshots = [BackgroundTransfer(taskID: 7, identity: identity, url: URL(string: saved.remoteURL),
                                               received: 32, expected: 80, isSuspended: true)]
        let store = DownloadStore(directory: folder, background: driver)
        try await eventually { store.records.first?.phase == .downloading }
        XCTAssertEqual(driver.resumes, [identity])
        XCTAssertTrue(driver.starts.isEmpty)
        XCTAssertTrue(driver.cancelledTasks.isEmpty)
        XCTAssertEqual(store.records.first?.attemptID, saved.attemptID)
        XCTAssertEqual(store.records.first?.received, 32)
        XCTAssertEqual(store.records.first?.expected, 80)
    }

    @MainActor func testRestoredPausedDownloadWithNoSurvivingSystemTaskBecomesRetryable() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        var saved = record(phase: .paused)
        saved.transport = .background
        saved.received = 16
        saved.expected = 80
        try JSONEncoder().encode([saved]).write(to: folder.appendingPathComponent("history.json"))
        let store = DownloadStore(directory: folder, background: driver)
        try await eventually { store.records.first?.phase == .failed }
        XCTAssertTrue(driver.starts.isEmpty, "A force-quit task cannot silently restart from zero on relaunch.")
        XCTAssertTrue(driver.resumes.isEmpty)
        XCTAssertNotNil(store.records.first?.error)
        XCTAssertEqual(store.records.first?.received, 16)
        store.retry(saved.id)
        XCTAssertEqual(driver.starts.count, 1)
        XCTAssertNotEqual(driver.starts.first?.1.attemptID, saved.attemptID)
    }

    @MainActor func testStreamingPauseAndResumePreservesThePartialFileAndOneDownloadRequest() async throws {
        let folder = try directory(), probe = DownloadTestProbe(), server = ControlledDownloadStream()
        let prefix = Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 0x35, count: 32_000)
        let suffix = Data(repeating: 0x68, count: 48_000)
        let (url, configuration) = streamConfiguration { server.begin($0, prefix: prefix) }
        let download = StreamingIPADownload(directory: folder, configuration: configuration,
            progress: { received, expected in probe.progress(received, expected) })
        var resolved = false
        let operation = Task {
            defer { resolved = true }
            return try await download.fetch(url)
        }
        defer { operation.cancel() }
        try await eventually { probe.received == Int64(prefix.count) }
        let partial = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: nil).first)

        download.pause()
        download.pause()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(resolved)
        XCTAssertEqual(try Data(contentsOf: partial), prefix)
        XCTAssertEqual(probe.received, Int64(prefix.count))
        XCTAssertEqual(server.calls, 1)

        download.resume()
        download.resume()
        server.finish(with: suffix)
        try await eventually { resolved }
        guard resolved else { operation.cancel(); _ = try? await operation.value; return }
        let (file, _) = try await operation.value
        XCTAssertEqual(file, partial)
        XCTAssertEqual(try Data(contentsOf: file), prefix + suffix)
        XCTAssertEqual(probe.received, Int64(prefix.count + suffix.count))
        XCTAssertEqual(server.calls, 1, "Resuming must retain the task instead of downloading the prefix again.")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
    }

    // MARK: - Fixtures and helpers

    private func record(phase: DownloadPhase = .downloading, attempt: UUID? = UUID()) -> DownloadRecord {
        DownloadRecord(id: UUID(), name: "Example", appID: "example", source: "source", iconURL: nil,
                       version: "1.0", channel: "Release", remoteURL: "https://example.com/app.ipa",
                       createdAt: Date(), phase: phase, attemptID: attempt)
    }
    private func response(_ url: String = "https://example.com/app.ipa", status: Int = 200) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: url)!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }
    private func ipa(in folder: URL) throws -> URL {
        let file = folder.appendingPathComponent(UUID().uuidString + ".temporary")
        try Data([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]).write(to: file)
        return file
    }

    private func streamConfiguration(_ handler: @escaping (StreamingDownloadHTTPStub) -> Void)
        -> (URL, URLSessionConfiguration) {
        let host = UUID().uuidString.lowercased() + ".download.test"
        StreamingDownloadHTTPStub.register(host: host, handler: handler)
        addTeardownBlock { StreamingDownloadHTTPStub.unregister(host: host) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StreamingDownloadHTTPStub.self]
        return (URL(string: "https://\(host)/app.ipa")!, configuration)
    }

    // MARK: - Test cases

    func testCompatibilityPolicyOnlyRetriesServiceOrTemporaryFileFailures() {
        for error in [URLError(.unknown), URLError(.backgroundSessionWasDisconnected),
                      URLError(.backgroundSessionRequiresSharedContainer), URLError(.cannotCreateFile),
                      NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteNoPermission.rawValue),
                      NSError(domain: NSCocoaErrorDomain, code: CocoaError.xpcConnectionInterrupted.rawValue),
                      NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))] as [Error] {
            XCTAssertTrue(DownloadFailure.allowsCompatibilityTransfer(error), "\(error)")
        }
        for error in [CancellationError(), URLError(.cancelled), URLError(.timedOut),
                      URLError(.notConnectedToInternet), URLError(.serverCertificateUntrusted),
                      InstallerError.invalidDownload, DownloadResponseError.httpStatus(404),
                      NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteOutOfSpace.rawValue),
                      NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))] as [Error] {
            XCTAssertFalse(DownloadFailure.allowsCompatibilityTransfer(error), "\(error)")
        }
        let wrappedFullDisk = NSError(domain: NSURLErrorDomain, code: URLError.unknown.rawValue,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])
        XCTAssertFalse(DownloadFailure.allowsCompatibilityTransfer(wrappedFullDisk))
        XCTAssertTrue(DownloadFailure.message(wrappedFullDisk).contains("storage"))
    }

    @MainActor func testUnavailableBackgroundServiceAutomaticallyCompletesSameRecordAndWaiter() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), probe = DownloadTestProbe()
        var sounds: [ButtonSound.Cue] = []
        let store = DownloadStore(directory: folder, fetch: { url, progress in
            probe.begin(); defer { probe.end() }
            let file = folder.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]).write(to: file)
            progress(8, 8)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, background: driver, sound: { sounds.append($0) })
        let waiting = Task { try await store.download(url: "https://example.com/app.ipa", name: "App", progress: { _, _ in }) }
        try await eventually { driver.starts.count == 1 }
        let original = driver.starts[0].1
        driver.onFailure?(original, URLError(.unknown))
        // Duplicate callbacks from the abandoned background task are harmless.
        driver.onFailure?(original, URLError(.cancelled))
        driver.onProgress?(original, 999_999, 999_999)
        driver.onFinished?(original, try ipa(in: folder), response())
        let file = try await waiting.value
        let completed = try XCTUnwrap(store.records.first)
        XCTAssertEqual(store.records.count, 1)
        XCTAssertEqual(completed.id, original.recordID)
        XCTAssertEqual(sounds, [.downloadStarted, .downloadFinished])
        XCTAssertEqual(completed.phase, .completed)
        XCTAssertEqual(completed.transport, .foreground)
        XCTAssertNotEqual(completed.attemptID, original.attemptID)
        XCTAssertEqual(completed.received, 8)
        XCTAssertEqual(file, store.file(for: completed))
        XCTAssertEqual(probe.calls, 1)
        XCTAssertEqual(driver.starts.count, 1)
        XCTAssertEqual(driver.cancellations, [original])
        XCTAssertEqual(DownloadStore(directory: folder).records.first?.transport, .foreground)
    }

    @MainActor func testUnreadableSystemTemporaryFileUsesAppOwnedCompatibilityDownload() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        let store = DownloadStore(directory: folder, fetch: { url, _ in
            let file = folder.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, background: driver)
        _ = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        let temporary = try ipa(in: folder)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: temporary.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path) }
        driver.onFinished?(driver.starts[0].1, temporary, response())
        try await eventually { store.records.first?.phase == .completed }
        XCTAssertEqual(store.records.first?.transport, .foreground)
        XCTAssertNotNil(store.file(for: try XCTUnwrap(store.records.first)))
    }

    @MainActor func testCompatibilityFailureDoesNotLoopAndRetryKeepsCompatibleTransport() async throws {
        let driver = TestBackgroundDownloads(), probe = DownloadTestProbe()
        let store = DownloadStore(directory: try directory(), fetch: { _, _ in
            probe.begin(); defer { probe.end() }
            throw URLError(.unknown)
        }, background: driver)
        let id = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        driver.onFailure?(driver.starts[0].1, URLError(.unknown))
        try await eventually { store.records.first?.phase == .failed }
        XCTAssertEqual(probe.calls, 1)
        XCTAssertFalse(store.records.first?.error == "unknown error")
        store.retry(id)
        try await eventually { probe.calls == 2 && store.records.first?.phase == .failed }
        XCTAssertEqual(driver.starts.count, 1, "Retry must not reuse the broken background service")
    }

    @MainActor func testCancelBeforeCompatibilityAttemptStartsDoesNotDownloadAndRetryStillWorks() async throws {
        let driver = TestBackgroundDownloads(), probe = DownloadTestProbe()
        let store = DownloadStore(directory: try directory(), fetch: { _, _ in
            probe.begin(); defer { probe.end() }
            throw URLError(.timedOut)
        }, background: driver)
        let id = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        driver.onFailure?(driver.starts[0].1, URLError(.unknown))
        store.cancel(id)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(probe.calls, 0)
        XCTAssertEqual(store.records.first?.phase, .cancelled)
        store.retry(id)
        try await eventually { store.records.first?.phase == .failed }
        XCTAssertEqual(probe.calls, 1)
    }

    @MainActor func testCompatibilityQueueIsLimitedAndForegroundRefreshDoesNotInterruptIt() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), probe = DownloadTestProbe()
        let store = DownloadStore(directory: folder, fetch: { url, _ in
            probe.begin(); defer { probe.end() }
            try await Task.sleep(for: .milliseconds(250))
            let file = folder.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)
            return (file, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, background: driver)
        for i in 0..<3 { store.enqueue(name: "App \(i)", url: "https://example.com/app\(i).ipa") }
        try await eventually { driver.starts.count == 3 }
        for (_, identity) in driver.starts { driver.onFailure?(identity, URLError(.unknown)) }
        try await eventually { probe.calls == 2 }
        await store.refreshBackgroundTransfers()
        XCTAssertEqual(store.records.filter { $0.phase == .downloading }.count, 2)
        XCTAssertEqual(store.records.filter { $0.phase == .queued }.count, 1)
        try await eventually { store.records.allSatisfy { $0.phase == .completed } }
        XCTAssertEqual(probe.calls, 3)
        XCTAssertEqual(probe.maximumActive, 2)
    }

    @MainActor func testDeleteCancelsCompatibilityAttemptAndLateBackgroundCompletionCannotRecreateIt() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), probe = DownloadTestProbe()
        let store = DownloadStore(directory: folder, fetch: { _, _ in
            probe.begin(); defer { probe.end() }
            try await Task.sleep(for: .seconds(10))
            throw URLError(.unknown)
        }, background: driver)
        let id = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        let original = driver.starts[0].1
        driver.onFailure?(original, URLError(.unknown))
        try await eventually { probe.calls == 1 }
        try await store.delete(id)
        driver.onFinished?(original, try ipa(in: folder), response())
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertEqual(probe.active, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(id.uuidString + ".ipa").path))
    }

    @MainActor func testStreamingTransportWritesMultipleChunksAndNormalizesUnknownLength() async throws {
        let folder = try directory(), probe = DownloadTestProbe()
        let payload = Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 0x7f, count: 2_000_000)
        let (url, configuration) = streamConfiguration { stub in
            stub.respond(status: 200, chunks: [Data(payload.prefix(1_000_000)), Data(payload.dropFirst(1_000_000))])
        }
        let (file, response) = try await StreamingIPADownload(directory: folder, configuration: configuration,
            progress: { received, expected in probe.progress(received, expected) }).fetch(url)
        XCTAssertEqual(file.deletingLastPathComponent().path, folder.path)
        XCTAssertEqual(file.pathExtension, "part")
        XCTAssertEqual(try Data(contentsOf: file), payload)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(probe.received, Int64(payload.count))
        XCTAssertEqual(probe.expected, 0)
    }

    @MainActor func testStreamingHTTPFailuresRemovePartialFilesAndShowUsefulMessages() async throws {
        for status in [403, 404, 429, 500] {
            let folder = try directory()
            let (url, configuration) = streamConfiguration { $0.respond(status: status, chunks: [Data("error".utf8)]) }
            do {
                _ = try await StreamingIPADownload(directory: folder, configuration: configuration, progress: { _, _ in }).fetch(url)
                XCTFail("HTTP errors must fail")
            } catch {
                XCTAssertTrue(error is DownloadResponseError)
                XCTAssertFalse(DownloadFailure.allowsCompatibilityTransfer(error))
            }
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        }
    }

    @MainActor func testStreamingCancellationRemovesPartialFileAndDoesNotHang() async throws {
        let folder = try directory(), probe = DownloadTestProbe()
        let (url, configuration) = streamConfiguration { $0.respond(status: 200, chunks: [Data(repeating: 42, count: 50_000)], finish: false) }
        let operation = Task {
            try await StreamingIPADownload(directory: folder, configuration: configuration,
                progress: { received, expected in probe.progress(received, expected) }).fetch(url)
        }
        try await eventually { probe.received > 0 }
        operation.cancel()
        do { _ = try await operation.value; XCTFail("Cancellation must throw") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @MainActor func testStreamingNetworkFailureRemovesPartialFileAndAlreadyCancelledNeverStarts() async throws {
        let folder = try directory(), probe = DownloadTestProbe()
        let (url, configuration) = streamConfiguration { stub in
            probe.begin(); defer { probe.end() }
            stub.client?.urlProtocol(stub, didFailWithError: URLError(.networkConnectionLost))
        }
        do {
            _ = try await StreamingIPADownload(directory: folder, configuration: configuration, progress: { _, _ in }).fetch(url)
            XCTFail("Network failure must throw")
        } catch { XCTAssertEqual((error as NSError).code, URLError.networkConnectionLost.rawValue) }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        let operation = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await StreamingIPADownload(directory: folder, configuration: configuration, progress: { _, _ in }).fetch(url)
        }
        do { _ = try await operation.value; XCTFail("Already cancelled must throw") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(probe.calls, 1)
    }

    @MainActor func testInterruptedCompatibilityDownloadRetainsRetryModeAfterRelaunch() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), probe = DownloadTestProbe()
        var saved = record()
        saved.transport = .foreground
        try JSONEncoder().encode([saved]).write(to: folder.appendingPathComponent("history.json"))
        let store = DownloadStore(directory: folder, fetch: { _, _ in
            probe.begin(); defer { probe.end() }
            throw URLError(.timedOut)
        }, background: driver)
        try await eventually { store.records.first?.phase == .failed }
        XCTAssertTrue(store.records.first?.error?.contains("Retry") == true)
        store.retry(saved.id)
        try await eventually { probe.calls == 1 && store.records.first?.phase == .failed }
        XCTAssertEqual(store.records.first?.transport, .foreground)
        XCTAssertTrue(driver.starts.isEmpty)
    }

    func testStreamingRedirectPolicyRejectsHTTPAndCredentials() {
        let download = StreamingIPADownload(directory: FileManager.default.temporaryDirectory, progress: { _, _ in })
        let url = URL(string: "https://example.com/app.ipa")!
        let task = URLSession.shared.dataTask(with: url)
        defer { task.cancel() }
        let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil)!
        for destination in ["http://example.com/app.ipa", "https://user:password@example.com/app.ipa"] {
            download.urlSession(URLSession.shared, task: task, willPerformHTTPRedirection: response,
                newRequest: URLRequest(url: URL(string: destination)!)) { XCTAssertNil($0) }
        }
        download.urlSession(URLSession.shared, task: task, willPerformHTTPRedirection: response,
            newRequest: URLRequest(url: URL(string: "https://cdn.example.com/app.ipa")!)) {
                XCTAssertEqual($0?.url?.host, "cdn.example.com")
            }
    }

    @MainActor func testLaunchCleanupOnlyRemovesGeneratedPartialFilesNotOtherFilesOrSymlinks() throws {
        let folder = try directory()
        let abandoned = folder.appendingPathComponent(UUID().uuidString + ".part")
        let unrelated = folder.appendingPathComponent("keep.part")
        let target = folder.appendingPathComponent("keep.ipa")
        let link = folder.appendingPathComponent(UUID().uuidString + ".part")
        let directory = folder.appendingPathComponent(UUID().uuidString + ".part")
        for file in [abandoned, unrelated, target] { try Data([42]).write(to: file) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        StreamingIPADownload.removeAbandonedFiles(in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: abandoned.path))
        for file in [unrelated, target, link, directory] { XCTAssertTrue(FileManager.default.fileExists(atPath: file.path)) }
    }

    func testDurableIdentityRejectsMalformedDescriptions() {
        let identity = BackgroundDownloadIdentity(recordID: UUID(), attemptID: UUID())
        XCTAssertEqual(BackgroundDownloadIdentity(identity.taskDescription), identity)
        for value in [nil, "", "bad/bad", UUID().uuidString, identity.taskDescription + "/extra"] {
            XCTAssertNil(BackgroundDownloadIdentity(value))
        }
    }

    @MainActor func testBackgroundConfigurationIsSystemOwnedAndNotDiscretionary() {
        let config = BackgroundDownloadSession.configuration()
        XCTAssertEqual(config.identifier, Bundle.main.bundleIdentifier! + ".downloads.v1")
        XCTAssertTrue(config.sessionSendsLaunchEvents)
        XCTAssertFalse(config.isDiscretionary)
        XCTAssertTrue(config.waitsForConnectivity)
        XCTAssertTrue(config.allowsCellularAccess)
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String],
            [Bundle.main.bundleIdentifier! + ".downloads.continued.*"])
        XCTAssertTrue((Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?.contains("processing") == true)
    }

    @MainActor func testReconnectUsesExistingTaskWithoutRestartingIt() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        let saved = record(), attempt = try XCTUnwrap(saved.attemptID)
        try JSONEncoder().encode([saved]).write(to: folder.appendingPathComponent("history.json"))
        driver.snapshots = [BackgroundTransfer(taskID: 7, identity: .init(recordID: saved.id, attemptID: attempt),
            url: URL(string: saved.remoteURL), received: 32, expected: 80)]
        let store = DownloadStore(directory: folder, background: driver)
        try await eventually { store.records.first?.received == 32 }
        XCTAssertEqual(store.records.first?.phase, .downloading)
        XCTAssertEqual(store.records.first?.expected, 80)
        XCTAssertTrue(driver.starts.isEmpty)
    }

    @MainActor func testMissingSystemTaskBecomesRetryableNotStuckDownloading() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        let saved = record()
        try JSONEncoder().encode([saved]).write(to: folder.appendingPathComponent("history.json"))
        let store = DownloadStore(directory: folder, background: driver)
        try await eventually { store.records.first?.phase == .failed }
        XCTAssertTrue(driver.starts.isEmpty)
        XCTAssertTrue(store.records.first?.error?.contains("Retry") == true)
        store.retry(saved.id)
        XCTAssertEqual(driver.starts.count, 1)
        XCTAssertNotEqual(driver.starts.first?.1.attemptID, saved.attemptID)
    }

    @MainActor func testReconnectComparesNormalizedURLsNotRawText() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        let saved = DownloadRecord(id: UUID(), name: "App", appID: "app", source: "source", iconURL: nil,
            version: "1.0", channel: nil, remoteURL: "https://example.com/App Name.ipa", createdAt: Date(),
            phase: .downloading, attemptID: UUID())
        try JSONEncoder().encode([saved]).write(to: folder.appendingPathComponent("history.json"))
        let encoded = try XCTUnwrap(URL(string: saved.remoteURL))
        XCTAssertNotEqual(encoded.absoluteString, saved.remoteURL)
        driver.snapshots = [BackgroundTransfer(taskID: 1, identity: .init(recordID: saved.id, attemptID: saved.attemptID!),
            url: encoded, received: 1, expected: 10)]
        let store = DownloadStore(directory: folder, background: driver)
        try await eventually { store.records.first?.received == 1 }
        XCTAssertEqual(store.records.first?.phase, .downloading)
        XCTAssertTrue(driver.cancelledTasks.isEmpty)
        XCTAssertTrue(driver.starts.isEmpty)
    }

    @MainActor func testQueuedTransfersAreSubmittedTogetherAndPersistedBeforeStarting() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        let saved = (0..<5).map { _ in record(phase: .queued, attempt: nil) }
        try JSONEncoder().encode(saved).write(to: folder.appendingPathComponent("history.json"))
        let store = DownloadStore(directory: folder, background: driver)
        try await eventually { driver.starts.count == 5 }
        let disk = try JSONDecoder().decode([DownloadRecord].self, from: Data(contentsOf: folder.appendingPathComponent("history.json")))
        XCTAssertTrue(disk.allSatisfy { $0.phase == .downloading && $0.attemptID != nil })
        XCTAssertEqual(store.records.count, 5)
    }

    @MainActor func testValidatedFileSurvivesTerminationBetweenFileMoveAndManifestSave() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), saved = record()
        try JSONEncoder().encode([saved]).write(to: folder.appendingPathComponent("history.json"))
        try FileManager.default.moveItem(at: ipa(in: folder), to: folder.appendingPathComponent(saved.id.uuidString + ".ipa"))
        let store = DownloadStore(directory: folder, background: driver)
        try await eventually { store.records.first?.phase == .completed }
        XCTAssertNotNil(store.file(for: try XCTUnwrap(store.records.first)))
        XCTAssertTrue(driver.starts.isEmpty)
    }

    @MainActor func testSessionDelegatesDeliverProgressConsumeFileAndCompleteEvents() async throws {
        let folder = try directory(), driver = BackgroundDownloadSession()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.downloadTask(with: URL(string: "https://example.com/app.ipa")!)
        let identity = BackgroundDownloadIdentity(recordID: UUID(), attemptID: UUID())
        task.taskDescription = identity.taskDescription
        var actual: (Int64, Int64)?
        driver.onProgress = { callbackID, received, expected in
            XCTAssertEqual(callbackID, identity); actual = (received, expected)
        }
        driver.urlSession(session, downloadTask: task, didWriteData: 8, totalBytesWritten: 8, totalBytesExpectedToWrite: 12)
        XCTAssertEqual(actual?.0, 8); XCTAssertEqual(actual?.1, 12)
        let temp = try ipa(in: folder), destination = folder.appendingPathComponent("retained.ipa")
        driver.onFinished = { callbackID, temporary, _ in
            XCTAssertEqual(callbackID, identity)
            do { try FileManager.default.moveItem(at: temporary, to: destination) }
            catch { XCTFail("Could not retain the delegate's file: \(error)") }
        }
        driver.urlSession(session, downloadTask: task, didFinishDownloadingTo: temp)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        var failed = false, eventsFinished = false
        driver.onFailure = { callbackID, _ in XCTAssertEqual(callbackID, identity); failed = true }
        driver.urlSession(session, task: task, didCompleteWithError: URLError(.notConnectedToInternet))
        XCTAssertTrue(failed)
        driver.onEventsFinished = { eventsFinished = true }
        driver.urlSessionDidFinishEvents(forBackgroundURLSession: session)
        try await eventually { eventsFinished }
    }

    @MainActor func testUnknownOrMismatchedSystemTasksAreCancelled() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        let saved = record()
        try JSONEncoder().encode([saved]).write(to: folder.appendingPathComponent("history.json"))
        driver.snapshots = [
            BackgroundTransfer(taskID: 1, identity: nil, url: nil, received: 0, expected: 0),
            BackgroundTransfer(taskID: 2, identity: .init(recordID: UUID(), attemptID: UUID()), url: nil, received: 0, expected: 0),
            BackgroundTransfer(taskID: 3, identity: .init(recordID: saved.id, attemptID: saved.attemptID!),
                url: URL(string: "https://example.com/different.ipa"), received: 0, expected: 0)
        ]
        let store = DownloadStore(directory: folder, background: driver)
        try await eventually { store.records.first?.phase == .failed }
        XCTAssertEqual(driver.cancelledTasks, [1, 2, 3])
    }

    @MainActor func testBackgroundProgressNormalizesUnknownSizeAndUpdatesActivity() async throws {
        let driver = TestBackgroundDownloads(), activities = TestDownloadActivities()
        let store = DownloadStore(directory: try directory(), background: driver, activities: activities)
        let id = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        let identity = driver.starts[0].1
        driver.onProgress?(identity, 120, -1)
        XCTAssertEqual(store.records.first?.received, 120)
        XCTAssertEqual(store.records.first?.expected, 0)
        XCTAssertEqual(activities.changes.last?.id, id)
        XCTAssertEqual(activities.changes.last?.received, 120)
        XCTAssertEqual(store.enqueue(name: "App", url: "https://example.com/app.ipa"), id)
        XCTAssertEqual(driver.starts.count, 1)
    }

    @MainActor func testBackgroundCompletionMovesTemporaryFileSynchronouslyAndRestoresHistory() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), activities = TestDownloadActivities()
        let store = DownloadStore(directory: folder, background: driver, activities: activities)
        _ = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        let temp = try ipa(in: folder)
        driver.onFinished?(driver.starts[0].1, temp, response())
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path), "Consume temp before delegate returns")
        let finished = try XCTUnwrap(store.records.first)
        XCTAssertEqual(finished.phase, .completed)
        XCTAssertNotNil(store.file(for: finished))
        XCTAssertEqual(finished.received, 8)
        XCTAssertEqual(finished.expected, 8)
        XCTAssertEqual(activities.changes.last?.phase, .completed)
        let restored = DownloadStore(directory: folder)
        XCTAssertEqual(restored.records.first?.phase, .completed)
    }

    @MainActor func testBackgroundRejectsHTMLAndUnsafeOrErrorResponses() async throws {
        for (signature, response) in [
            (Data("<html>error</html>".utf8), response()),
            (Data([0x50, 0x4B, 0x03, 0x04]), response("http://example.com/app.ipa")),
            (Data([0x50, 0x4B, 0x03, 0x04]), response("https://user:password@example.com/app.ipa")),
            (Data([0x50, 0x4B, 0x03, 0x04]), response(status: 404))
        ] {
            let folder = try directory(), driver = TestBackgroundDownloads()
            var sounds: [ButtonSound.Cue] = []
            let store = DownloadStore(directory: folder, background: driver, sound: { sounds.append($0) })
            _ = store.enqueue(name: "App", url: "https://example.com/app.ipa")
            try await eventually { driver.starts.count == 1 }
            let temp = folder.appendingPathComponent("invalid.tmp")
            try signature.write(to: temp)
            driver.onFinished?(driver.starts[0].1, temp, response)
            XCTAssertEqual(store.records.first?.phase, .failed)
            XCTAssertEqual(sounds, [.downloadStarted])
            XCTAssertNil(store.file(for: try XCTUnwrap(store.records.first)))
        }
    }

    @MainActor func testOldAttemptCannotChangeRetryOrRecreateDeletedFile() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads(), activities = TestDownloadActivities()
        let store = DownloadStore(directory: folder, background: driver, activities: activities)
        let id = store.enqueue(name: "App", url: "https://example.com/app.ipa")
        try await eventually { driver.starts.count == 1 }
        let old = driver.starts[0].1
        store.cancel(id)
        XCTAssertEqual(driver.cancellations, [old])
        store.retry(id)
        let current = driver.starts[1].1
        XCTAssertNotEqual(old.attemptID, current.attemptID)
        driver.onFailure?(old, URLError(.cancelled))
        driver.onProgress?(old, 999, 1000)
        driver.onFinished?(old, try ipa(in: folder), response())
        XCTAssertEqual(store.records.first?.phase, .downloading)
        XCTAssertEqual(store.records.first?.received, 0)
        try await store.delete(id)
        driver.onFinished?(current, try ipa(in: folder), response())
        driver.onFailure?(current, URLError(.cancelled))
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(id.uuidString + ".ipa").path))
        XCTAssertTrue(activities.removed.contains(id))
        XCTAssertTrue(DownloadStore(directory: folder).records.isEmpty)
    }

    @MainActor func testCancelWhileReconnectingDoesNotResumeCancelledTask() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        let saved = record()
        try JSONEncoder().encode([saved]).write(to: folder.appendingPathComponent("history.json"))
        driver.snapshots = [BackgroundTransfer(taskID: 1, identity: .init(recordID: saved.id, attemptID: saved.attemptID!),
            url: URL(string: saved.remoteURL), received: 2, expected: 8)]
        let store = DownloadStore(directory: folder, background: driver)
        store.cancel(saved.id)
        try await eventually { driver.cancelledTasks == [1] }
        XCTAssertEqual(store.records.first?.phase, .cancelled)
        XCTAssertTrue(driver.starts.isEmpty)
    }

    @MainActor func testBackgroundEventsCompletionWaitsForActivityUpdates() async throws {
        let driver = TestBackgroundDownloads(), activities = TestDownloadActivities()
        activities.holdFlush = true
        let store = DownloadStore(directory: try directory(), background: driver, activities: activities)
        var completed = false
        store.handleBackgroundEvents { completed = true }
        let callback = Task { await driver.onEventsFinished?() }
        try await eventually { activities.flushGate != nil }
        XCTAssertFalse(completed)
        activities.flushGate?.resume()
        await callback.value
        XCTAssertTrue(completed)
        completed = false
        activities.holdFlush = false
        await driver.onEventsFinished?()
        XCTAssertFalse(completed, "UIKit completion must be delivered exactly once")
    }

    @MainActor func testBackgroundDownloadWaiterResolvesAndCancellationUnblocks() async throws {
        let folder = try directory(), driver = TestBackgroundDownloads()
        let store = DownloadStore(directory: folder, background: driver)
        let waiter = Task { try await store.download(url: "https://example.com/app.ipa", name: "App", progress: { _, _ in }) }
        try await eventually { driver.starts.count == 1 }
        driver.onFinished?(driver.starts[0].1, try ipa(in: folder), response())
        let file = try await waiter.value
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let second = Task { try await store.download(url: "https://example.com/second.ipa", name: "Second", progress: { _, _ in }) }
        try await eventually { driver.starts.count == 2 }
        second.cancel()
        do { _ = try await second.value; XCTFail("Cancelled waiter must throw") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    @MainActor func testInvalidURLDoesNotLeaveBackgroundWaiterHanging() async throws {
        let driver = TestBackgroundDownloads()
        var sounds: [ButtonSound.Cue] = []
        let store = DownloadStore(directory: try directory(), background: driver, sound: { sounds.append($0) })
        try await eventually { driver.restores == 1 }
        do {
            _ = try await store.download(url: "http://example.com/app.ipa", name: "Invalid", progress: { _, _ in })
            XCTFail("Insecure URL must fail")
        } catch { XCTAssertTrue(error is InstallerError) }
        XCTAssertTrue(driver.starts.isEmpty)
        XCTAssertTrue(sounds.isEmpty)
    }

    func testLiveActivityStateClampsProgressAndContainsNoDownloadURL() throws {
        let state = DownloadActivityAttributes.ContentState(phase: .downloading, received: 200, expected: 100)
        XCTAssertEqual(state.fraction, 1)
        XCTAssertNil(DownloadActivityAttributes.ContentState(phase: .downloading, received: 5, expected: 0).fraction)
        XCTAssertEqual(DownloadActivityAttributes.ContentState(phase: .downloading, received: -5, expected: 100).fraction, 0)
        let attributes = DownloadActivityAttributes(recordID: UUID(), attemptID: UUID(), name: "App", version: "1.0",
            urlScheme: "ryp0", red: 0, green: 0.7, blue: 0.65)
        XCTAssertEqual(attributes.downloadsURL?.absoluteString, "ryp0://downloads")
        let encoded = try JSONEncoder().encode(attributes)
        XCTAssertLessThan(encoded.count + (try JSONEncoder().encode(state)).count, 4096)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("https://"))
    }

    func testPausedActivityRetainsProgressAndExplainsHowToResume() throws {
        let state = DownloadActivityAttributes.ContentState(phase: .paused, received: 32, expected: 80)
        let roundTrip = try JSONDecoder().decode(DownloadActivityAttributes.ContentState.self,
                                                 from: JSONEncoder().encode(state))
        XCTAssertEqual(roundTrip, state, "The persisted activity must preserve a paused transfer and its byte counts.")
        XCTAssertEqual(roundTrip.phase.rawValue, "paused")
        XCTAssertTrue(roundTrip.phase.isActive, "Paused work must remain cancellable and eligible to resume.")
        XCTAssertEqual(roundTrip.fraction, 0.4)
        XCTAssertEqual(roundTrip.symbol, "pause.circle.fill")
        XCTAssertEqual(roundTrip.status, String(localized: "Paused · Open ryP0 to resume"))
        XCTAssertNotEqual(roundTrip.status,
                          DownloadActivityAttributes.ContentState(phase: .downloading, received: 32, expected: 80).status)
        XCTAssertFalse(DownloadPhase.cancelled.isActive)
        XCTAssertFalse(DownloadPhase.completed.isActive)
    }

    @MainActor func testLiveActivityExtensionEmbeddedWithMatchingVersion() throws {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool, true)
        let pluginName = "ryP0Downloads.appex"
        let pluginURL = try XCTUnwrap(Bundle.main.builtInPlugInsURL).appendingPathComponent(pluginName)
        let plugin = try XCTUnwrap(Bundle(url: pluginURL))
        XCTAssertEqual(plugin.bundleIdentifier, Bundle.main.bundleIdentifier! + ".downloads")
        for key in ["CFBundleVersion", "CFBundleShortVersionString"] {
            XCTAssertEqual(plugin.object(forInfoDictionaryKey: key) as? String, Bundle.main.object(forInfoDictionaryKey: key) as? String)
        }
    }

    @MainActor func testLiveActivityCardLayoutsAndPreviews() async throws {
        let attributes = DownloadActivityAttributes(recordID: UUID(), attemptID: UUID(), name: "AltStore", version: "2.3.1",
            urlScheme: "ryp0", red: 0, green: 0.7, blue: 0.65)
        for (phase, expected) in [(DownloadPhase.downloading, Int64(100_000_000)), (.downloading, 0),
                                  (.paused, 100_000_000), (.paused, 0), (.completed, 100_000_000), (.failed, 0)] {
            for scheme in [ColorScheme.dark, .light] {
                let view = DownloadActivityCard(attributes: attributes,
                    state: .init(phase: phase, received: 42_000_000, expected: expected))
                    .background(Color(uiColor: .secondarySystemBackground)).environment(\.colorScheme, scheme)
                let host = UIHostingController(rootView: view)
                host.safeAreaRegions = []
                let size = host.sizeThatFits(in: CGSize(width: 361, height: 500))
                XCTAssertLessThanOrEqual(size.height, 170)
                host.view.frame = CGRect(origin: .zero, size: size)
                let previous = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows).first(where: \.isKeyWindow)
                let window = UIWindow(frame: host.view.frame)
                window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
                window.rootViewController = host
                window.makeKeyAndVisible()
                defer { window.isHidden = true; previous?.makeKeyAndVisible() }
                try await Task.sleep(for: .milliseconds(100))
                host.view.layoutIfNeeded()
                let image = UIGraphicsImageRenderer(size: size).image { _ in
                    host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "Live Activity \(phase.rawValue) \(expected) \(scheme)"
                attachment.lifetime = .keepAlways
                add(attachment)
                if phase == .downloading && expected > 0 && scheme == .dark {
                    try image.pngData()?.write(to: URL(fileURLWithPath: "/tmp/ryp0-live-activity-dark.png"))
                }
                if phase == .downloading && expected > 0 && scheme == .light {
                    try image.pngData()?.write(to: URL(fileURLWithPath: "/tmp/ryp0-live-activity-light.png"))
                }
                if phase == .paused && expected > 0 && scheme == .dark {
                    try image.pngData()?.write(to: URL(fileURLWithPath: "/tmp/ryp0-live-activity-paused.png"))
                }
            }
        }
    }
}

// MARK: - TIPAPackage Download Tests

final class TIPAPackageDownloadTests: XCTestCase {

    // MARK: - Test cases

    @MainActor func testTIPAIsPreservedSharedWithItsTypeAndDeletedAfterRelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DownloadStore(directory: folder) { _, _ in
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04, 0x22]).write(to: temporary)
            return (temporary, HTTPURLResponse(url: URL(string: "https://cdn.example.com/blob")!, statusCode: 200,
                                               httpVersion: nil, headerFields: nil)!)
        }
        let saved = try await store.download(url: "https://example.com/App.TIPA?download=1", name: "App", progress: { _, _ in })
        XCTAssertEqual(saved.pathExtension, "tipa")
        let restored = DownloadStore(directory: folder)
        let record = try XCTUnwrap(restored.records.first)
        XCTAssertEqual(restored.file(for: record), saved)
        XCTAssertEqual(record.packageType, "TIPA")
        let share = try DownloadedPackageShare(recordID: record.id, downloads: restored)
        XCTAssertEqual(share.itemProvider().registeredTypeIdentifiers, [DownloadedPackageShare.tipaTypeIdentifier])
        XCTAssertEqual(share.itemProvider().suggestedName, saved.lastPathComponent)
        XCTAssertEqual(try PackageFileExport.savedDownload(record.id, from: restored).url.pathExtension, "tipa")
        try await restored.delete(record.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
        XCTAssertTrue(DownloadStore(directory: folder).records.isEmpty)
    }

    @MainActor func testResponseTIPAFilenamePreservesFormatWithoutTrustingItsPath() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DownloadStore(directory: folder) { url, _ in
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data([0x50, 0x4B, 0x03, 0x04]).write(to: temporary)
            return (temporary, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Disposition": "attachment; filename=\"../../App.tipa\""])!)
        }
        let saved = try await store.download(url: "https://example.com/download", name: "App", progress: { _, _ in })
        let record = try XCTUnwrap(store.records.first)
        XCTAssertEqual(saved.lastPathComponent, record.id.uuidString + ".tipa")
        XCTAssertEqual(saved.deletingLastPathComponent().path, folder.path)
        var forged = record
        forged.filename = "../App.tipa"
        XCTAssertNil(store.file(for: forged))
    }

    @MainActor func testBackgroundTIPAFileRecoversAfterMoveBeforeManifestWasSaved() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let record = DownloadRecord(id: UUID(), name: "App", appID: "app", source: "source", iconURL: nil,
            version: "1.0", channel: nil, remoteURL: "https://example.com/App.tipa", createdAt: Date(),
            phase: .downloading, attemptID: UUID(), transport: .background)
        try JSONEncoder().encode([record]).write(to: folder.appendingPathComponent("history.json"))
        let saved = folder.appendingPathComponent(record.id.uuidString + ".tipa")
        try Data([0x50, 0x4B, 0x03, 0x04]).write(to: saved)
        let store = DownloadStore(directory: folder, background: TestBackgroundDownloads())
        for _ in 0..<100 where store.records.first?.phase != .completed { await Task.yield() }
        XCTAssertEqual(store.records.first?.phase, .completed)
        XCTAssertEqual(store.records.first.flatMap { store.file(for: $0) }, saved)
    }
}
