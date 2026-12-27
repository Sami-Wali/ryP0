import XCTest
@testable import ryP0

final class InstalledUpdatesListIndexTests: XCTestCase {
    @MainActor func testAllLocationsKeepStatusNaturalNameOrderAndDistinctLocationIDs() async throws {
        let (live, _) = try await store(.liveContainer, entries: [
            entry("same", name: "App 10", status: .updateAvailable),
            entry("older", name: "App 2", status: .upToDate)
        ])
        let (z, _) = try await store(.zContainer, entries: [
            entry("same", name: "App 2", status: .updateAvailable),
            entry("missing", name: "Alpha", status: .noSource)
        ])
        let index = InstalledUpdatesListIndex()
        let result = index.snapshot(stores: [live, z], query: "")
        XCTAssertEqual(result.items.map { $0.entry.installed.name }, ["App 2", "App 10", "App 2", "Alpha"])
        XCTAssertEqual(Set(result.items.map(\.id)).count, 4)
        XCTAssertTrue(result.items[0].store === z)
        XCTAssertEqual(index.snapshot(stores: [live, z], query: "APP 2").items.count, 2)
        XCTAssertEqual(index.snapshot(stores: [live, z], query: "ORG.EXAMPLE.same").items.count, 2)
        XCTAssertTrue(index.snapshot(stores: [live, z], query: "not installed").items.isEmpty)
        XCTAssertEqual(index.snapshot(stores: [live], query: "").items.map(\.entry.id), ["same", "older"],
                       "A single location must retain the store's existing order.")
    }

    @MainActor func testSameCountContentChangesAndStoreReplacementInvalidateTheSnapshot() async throws {
        let (live, box) = try await store(.liveContainer, entries: [entry("same", name: "Before")])
        let index = InstalledUpdatesListIndex()
        let original = index.snapshot(stores: [live], query: "")
        XCTAssertTrue(index.snapshot(stores: [live], query: "") === original)
        live.dismissError()
        XCTAssertTrue(index.snapshot(stores: [live], query: "") === original,
                      "Progress/error publications must not rebuild unchanged list data.")
        box.replace([entry("same", name: "After", status: .upToDate)])
        await live.refresh(sources: [])
        let updated = index.snapshot(stores: [live], query: "")
        XCTAssertFalse(updated === original)
        XCTAssertEqual(updated.items.first?.entry.installed.name, "After")
        XCTAssertEqual(updated.items.first?.entry.status, .upToDate)
        let (replacement, _) = try await store(.liveContainer, entries: [entry("same", name: "Replacement")])
        XCTAssertEqual(index.snapshot(stores: [replacement], query: "").items.first?.entry.installed.name, "Replacement")
        live.disconnectFolder()
        XCTAssertTrue(index.snapshot(stores: [live], query: "").items.isEmpty)
    }

    @MainActor func testWarmListUpdatesReuseThePreparedOrderingAndSearchResult() async throws {
        let entries = (0..<200).reversed().map { entry("app-\($0)", name: "App \($0)") }
        let (live, _) = try await store(.liveContainer, entries: entries)
        let (z, _) = try await store(.zContainer, entries: entries)
        let stores = [live, z]
        let index = InstalledUpdatesListIndex()
        let prepared = index.snapshot(stores: stores, query: "App 1")
        let repetitions = 60
        let coldStart = ProcessInfo.processInfo.systemUptime
        for _ in 0..<repetitions {
            XCTAssertEqual(InstalledUpdatesListIndex().snapshot(stores: stores, query: "App 1").items.map(\.id),
                           prepared.items.map(\.id))
        }
        let coldTime = ProcessInfo.processInfo.systemUptime - coldStart
        let warmStart = ProcessInfo.processInfo.systemUptime
        for _ in 0..<repetitions {
            XCTAssertTrue(index.snapshot(stores: stores, query: "App 1") === prepared)
        }
        let warmTime = ProcessInfo.processInfo.systemUptime - warmStart
        XCTAssertLessThan(warmTime, coldTime)
        let message = "\(repetitions) updates of 400 installed rows: rebuilt \(coldTime * 1_000) ms; reused \(warmTime * 1_000) ms. List preparation CPU comparison, not device FPS."
        let attachment = XCTAttachment(string: message)
        attachment.name = "Updates list preparation reuse"
        attachment.lifetime = .keepAlways
        add(attachment)
        print(message)
    }

    private func entry(_ id: String, name: String, status: InstalledUpdateStatus = .noSource) -> InstalledAppUpdate {
        let app = InstalledApplication(id: id, name: name, bundleIdentifier: "org.example.\(id)",
            version: "1.0", buildVersion: nil, bundleURL: URL(fileURLWithPath: "/fixture/\(id).app"),
            iconURL: nil, locationName: "Fixture")
        return InstalledAppUpdate(installed: app, candidates: [], selectedCandidate: nil, status: status, note: nil)
    }

    @MainActor private func store(_ container: InstalledAppContainer, entries: [InstalledAppUpdate]) async throws
        -> (InstalledAppsStore, UpdatesEntriesBox) {
        let suite = "ryp0-updates-index-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let box = UpdatesEntriesBox(entries)
        let store = InstalledAppsStore(container: container, defaults: defaults,
            hostedRoots: [LiveContainerScanRoot(url: URL(fileURLWithPath: "/fixture"), name: "Fixture")],
            matchUpdates: { _, _, _ in box.read() },
            scan: { _ in LiveContainerScanResult(apps: [], warnings: [], scannedLocations: []) })
        await store.refresh(sources: [])
        return (store, box)
    }
}

private final class UpdatesEntriesBox: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [InstalledAppUpdate]
    init(_ entries: [InstalledAppUpdate]) { self.entries = entries }
    func read() -> [InstalledAppUpdate] { lock.lock(); defer { lock.unlock() }; return entries }
    func replace(_ entries: [InstalledAppUpdate]) { lock.lock(); defer { lock.unlock() }; self.entries = entries }
}
