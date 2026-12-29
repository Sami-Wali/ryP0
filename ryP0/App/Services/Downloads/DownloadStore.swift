import Combine
import Foundation
import UIKit

// MARK: - Persistent download queue

/// Prefer system-owned background transfers. A failed service/temporary-file
/// handoff falls back once to a streamed, app-owned file, with continued
/// background execution on supported systems.
@MainActor
final class DownloadStore: ObservableObject {
    typealias Fetch = @Sendable (URL, @escaping @Sendable (Int64, Int64) -> Void) async throws -> (URL, URLResponse)
    static let shared = DownloadStore()
    @Published private(set) var records: [DownloadRecord] = []
    @Published private(set) var storageError: String?
    @Published private(set) var unseenIds: Set<UUID> = []
    @Published private(set) var recentNotificationRevision = 0
    @Published private(set) var recentNotificationTitle: String?
    private let directory: URL
    private let fetch: Fetch?
    private let background: BackgroundDownloading?
    private let activities: DownloadActivityManaging?
    private let execution: DownloadBackgroundExecuting?
    private var executionRecords = Set<UUID>()
    private var restoring = false
    private var backgroundCompletionHandlers: [() -> Void] = []
    private var lastProgress: [UUID: Date] = [:]
    private var lastProgressSave = Date.distantPast
    private var operations: [UUID: Task<Void, Never>] = [:]
    private var streams: [UUID: StreamingIPADownload] = [:]
    private var pendingStartSounds = Set<UUID>()
    private let sound: (ButtonSound.Cue) -> Void
    private var applicationIsInBackground = false
    private var waiters: [UUID: [CheckedContinuation<URL, Error>]] = [:]
    private var progressObservers: [UUID: [UUID: @Sendable (Int64, Int64) -> Void]] = [:]

    // MARK: - Initialization and restored history

    init(directory: URL? = nil, fetch: Fetch? = nil, background: BackgroundDownloading? = nil,
         activities: DownloadActivityManaging? = nil, execution: DownloadBackgroundExecuting? = nil,
         sound: ((ButtonSound.Cue) -> Void)? = nil) {
        let production = directory == nil && fetch == nil
        let directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        self.sound = sound ?? { cue in
            if production { ButtonSound.play(cue) }
        }
        self.directory = directory
        self.fetch = fetch
        // Isolated test stores never attach to the production OS session.
        self.background = background ?? (production ? BackgroundDownloadSession() : nil)
        self.activities = activities ?? (production ? DownloadLiveActivities() : nil)
        self.execution = execution ?? (production ? DownloadBackgroundExecution.make() : nil)
        applicationIsInBackground = production && UIApplication.shared.applicationState == .background
        do {
            try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
            if production {
                StreamingIPADownload.removeAbandonedFiles(in: self.directory.appendingPathComponent("Partial", isDirectory: true))
            }
            var folder = self.directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                                  ofItemAtPath: folder.path)
            let manifest = self.directory.appendingPathComponent("history.json")
            if FileManager.default.fileExists(atPath: manifest.path) {
                records = try JSONDecoder().decode([DownloadRecord].self, from: Data(contentsOf: manifest))
            }
            for index in records.indices {
                if self.background == nil && records[index].phase.isActive {
                    records[index].phase = .failed
                    records[index].error = String(localized: "Download interrupted. Tap Retry to download again.")
                }
            }
            persist()
        } catch { storageError = error.localizedDescription }
        self.execution?.onExpiration = { [weak self] in self?.pauseCompatibilityDownloads(reportActivity: false) }
        if let background = self.background {
            background.onProgress = { [weak self] identity, received, expected in
                guard let self, self.matches(identity) else { return }
                self.updateProgress(identity.recordID, received: received, expected: expected)
            }
            background.onFinished = { [weak self] identity, file, response in
                self?.finishBackground(identity, temporary: file, response: response)
            }
            background.onFailure = { [weak self] identity, error in
                self?.failBackground(identity, error: error)
            }
            background.onEventsFinished = { [weak self] in
                guard let self else { return }
                self.persist()
                await self.activities?.flush()
                let handlers = self.backgroundCompletionHandlers
                self.backgroundCompletionHandlers.removeAll()
                for handler in handlers { handler() }
            }
            restoring = true
            Task { await restoreBackgroundTransfers() }
        }
    }

    // MARK: - Tab bar notification state

    var activeDownloadCount: Int {
        records.filter(\.phase.isActive).count
    }

    var activeDownloadProgress: Double? {
        let active = records.filter(\.phase.isActive)
        guard !active.isEmpty else { return nil }
        // Expected lengths come from the network and can add up past Int64.max.
        let expected = active.reduce(0.0) { $0 + Double(max(0, $1.expected)) }
        guard expected > 0 else { return nil }
        let received = active.reduce(0.0) { $0 + Double(min(max(0, $1.received), max(0, $1.expected))) }
        return min(1, max(0, received / expected))
    }

    var badgeCount: Int {
        let active = Set(records.filter(\.phase.isActive).map(\.id))
        let unseen = unseenIds.filter { id in records.contains(where: { $0.id == id }) }
        return active.union(unseen).count
    }

    func markDownloadsViewed() {
        guard !unseenIds.isEmpty else { return }
        unseenIds.removeAll()
    }

    private func notifyDownloadEnqueued(id: UUID, name: String) {
        unseenIds.insert(id)
        recentNotificationTitle = name
        recentNotificationRevision += 1
    }

    // MARK: - Queue and download controls

    @discardableResult
    func start(app: RepositoryApp, version: AppVersion, source: String) -> UUID {
        enqueue(name: app.name, appID: app.id, source: source, iconURL: app.iconURL,
                version: version.version, buildVersion: version.buildVersion,
                channel: version.releaseChannel,
                ipaBundleIdentifier: app.installationIdentity(for: version)?.bundleIdentifier,
                url: version.downloadURL)
    }

    @discardableResult
    func enqueue(name: String, appID: String = "", source: String = "", iconURL: String? = nil,
                 version: String = "", buildVersion: String? = nil, channel: String? = nil,
                 ipaBundleIdentifier: String? = nil, url: String) -> UUID {
        if let existing = records.first(where: {
            $0.appID == appID && $0.source == source && $0.remoteURL == url && $0.version == version
                && $0.buildVersion == buildVersion && $0.channel == channel
                && $0.ipaBundleIdentifier == ipaBundleIdentifier && ($0.phase.isActive
                || ($0.phase == .completed && file(for: $0) != nil))
        }) {
            notifyDownloadEnqueued(id: existing.id, name: existing.name)
            return existing.id
        }
        let record = DownloadRecord(id: UUID(), name: name, appID: appID, source: source, iconURL: iconURL,
                                    version: version, channel: channel, remoteURL: url, createdAt: Date(),
                                    phase: .queued,
                                    buildVersion: buildVersion, ipaBundleIdentifier: ipaBundleIdentifier)
        pendingStartSounds.insert(record.id)
        records.insert(record, at: 0)
        notifyDownloadEnqueued(id: record.id, name: record.name)
        persist()
        pump()
        return record.id
    }

    func file(for record: DownloadRecord) -> URL? {
        guard record.phase == .completed, let filename = record.filename,
              packageFiles(record.id).contains(where: { $0.lastPathComponent == filename }) else { return nil }
        let file = directory.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func retry(_ id: UUID) {
        guard let index = records.firstIndex(where: { $0.id == id }), operations[id] == nil,
              !records[index].phase.isActive,
              records[index].phase != .completed || file(for: records[index]) == nil else { return }
        pendingStartSounds.insert(id)
        activities?.remove(id)
        records[index].phase = .queued
        records[index].received = 0
        records[index].expected = 0
        records[index].error = nil
        records[index].attemptID = nil
        records[index].filename = nil
        persist()
        pump()
    }

    func cancel(_ id: UUID) {
        guard let index = records.firstIndex(where: { $0.id == id }),
              records[index].phase.isActive else { return }
        records[index].phase = .cancelled
        records[index].error = nil
        if let attempt = records[index].attemptID {
            background?.cancel(BackgroundDownloadIdentity(recordID: id, attemptID: attempt))
        }
        operations[id]?.cancel()
        reportActivity(records[index])
        resolve(id, result: .failure(CancellationError()))
        persist()
        pump()
    }

    // MARK: - Saved-file deletion

    /// Delete only this record's generated package paths, never a path from metadata.
    /// Wait for cancellation so a finishing transfer cannot recreate the file.
    func delete(_ id: UUID) async throws {
        guard records.contains(where: { $0.id == id }) else { return }
        let operation = operations[id]
        cancel(id)
        await operation?.value
        try removePackageFiles(id)
        records.removeAll { $0.id == id }
        unseenIds.remove(id)
        lastProgress[id] = nil
        activities?.remove(id)
        do {
            try JSONEncoder().encode(records).write(to: directory.appendingPathComponent("history.json"), options: .atomic)
            storageError = nil
        } catch {
            storageError = String(localized: "The package was deleted, but its saved history could not be updated. \(error.localizedDescription)")
            throw error
        }
    }

    // MARK: - Awaited downloads and progress observers

    func download(url: String, name: String, version: String = "", channel: String? = nil, iconURL: String? = nil,
                  progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        let id = enqueue(name: name, iconURL: iconURL, version: version, channel: channel, url: url)
        let observer = UUID()
        progressObservers[id, default: [:]][observer] = progress
        defer { progressObservers[id]?[observer] = nil }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let record = records.first(where: { $0.id == id }), let file = file(for: record) {
                    continuation.resume(returning: file)
                } else if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if let record = records.first(where: { $0.id == id }), !record.phase.isActive {
                    continuation.resume(throwing: record.phase == .cancelled ? CancellationError() : InstallerError.invalidDownload)
                } else {
                    waiters[id, default: []].append(continuation)
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    // MARK: - Queue scheduling and foreground transfers

    // A transport fallback continues the same user request.
    private func playStartIfNeeded(_ id: UUID) {
        if pendingStartSounds.remove(id) != nil { sound(.downloadStarted) }
    }

    private func pump() {
        guard !restoring else { return }
        if let background {
            // Submit the queue together: chaining new transfers from background wake-ups
            // triggers iOS's rate limiter and needlessly delays subsequent downloads.
            for index in records.indices.reversed()
                where records[index].phase == .queued && records[index].transport != .foreground {
                guard let url = CatalogClient.secureURL(records[index].remoteURL) else {
                    records[index].phase = .failed
                    records[index].error = InstallerError.invalidDownload.localizedDescription
                    resolve(records[index].id, result: .failure(InstallerError.invalidDownload))
                    continue
                }
                // Never mistake a previous failed attempt's file for this retry
                // when recovering from a process termination between move/persist.
                do {
                    try removePackageFiles(records[index].id)
                } catch {
                    records[index].phase = .failed
                    records[index].error = error.localizedDescription
                    resolve(records[index].id, result: .failure(error))
                    continue
                }
                let identity = BackgroundDownloadIdentity(recordID: records[index].id, attemptID: UUID())
                records[index].attemptID = identity.attemptID
                records[index].transport = .background
                records[index].phase = .downloading
                // Persist the attempt before starting so callbacks can be mapped after relaunch.
                persist()
                guard storageError == nil else {
                    records[index].phase = .failed
                    records[index].error = String(localized: "Could not save the download queue. Please try again.")
                    resolve(records[index].id, result: .failure(InstallerError.invalidDownload))
                    continue
                }
                reportActivity(records[index])
                playStartIfNeeded(identity.recordID)
                background.start(url, identity: identity)
            }
            persist()
        }
        for record in records.reversed() where record.phase == .queued && operations[record.id] == nil
            && (background == nil || record.transport == .foreground) {
            guard !applicationIsInBackground || execution?.isActive == true else { break }
            guard operations.count < 2 else { break }
            operations[record.id] = Task { await self.run(record) }
        }
    }

    private func run(_ record: DownloadRecord) async {
        let id = record.id
        defer { streams[id] = nil; operations[id] = nil; persist(); pump() }
        guard !Task.isCancelled, let index = records.firstIndex(where: { $0.id == id }),
              records[index].phase == .queued else { return }
        let identity = BackgroundDownloadIdentity(recordID: id, attemptID: UUID())
        records[index].attemptID = identity.attemptID
        records[index].transport = .foreground
        records[index].phase = .downloading
        persist()
        guard storageError == nil else {
            records[index].phase = .failed
            records[index].error = String(localized: "Could not save the download queue. Please try again.")
            resolve(id, result: .failure(InstallerError.invalidDownload))
            return
        }
        beginCompatibilityExecution()
        reportActivity(records[index])
        do {
            guard let url = CatalogClient.secureURL(record.remoteURL) else { throw InstallerError.invalidDownload }
            // A retry must not recover an older IPA/TIPA if this attempt is
            // interrupted before the new temporary package reaches its final path.
            try removePackageFiles(id)
            let progress: @Sendable (Int64, Int64) -> Void = { [weak self] received, expected in
                Task { @MainActor in
                    guard let self, self.matches(identity) else { return }
                    self.updateProgress(id, received: received, expected: expected)
                }
            }
            playStartIfNeeded(id)
            let temporary: URL, response: URLResponse
            if let fetch {
                (temporary, response) = try await fetch(url, progress)
            } else {
                let stream = StreamingIPADownload(directory: directory.appendingPathComponent("Partial", isDirectory: true),
                                                  progress: progress)
                streams[id] = stream
                (temporary, response) = try await stream.fetch(url)
            }
            defer { try? FileManager.default.removeItem(at: temporary) }
            try Task.checkCancellation()
            try saveDownload(id, temporary: temporary, response: response)
        } catch {
            if matches(identity), let index = records.firstIndex(where: { $0.id == id }) {
                records[index].phase = Task.isCancelled ? .cancelled : .failed
                records[index].error = Task.isCancelled ? nil : DownloadFailure.message(error)
                reportActivity(records[index])
            }
            resolve(id, result: .failure(error))
        }
    }

    private func updateProgress(_ id: UUID, received: Int64, expected: Int64) {
        guard let index = records.firstIndex(where: { $0.id == id }),
              [.downloading, .paused].contains(records[index].phase) else { return }
        for observer in progressObservers[id]?.values ?? [:].values { observer(received, expected) }
        guard Date().timeIntervalSince(lastProgress[id] ?? .distantPast) >= 0.25 else { return }
        lastProgress[id] = Date()
        records[index].received = max(0, received)
        records[index].expected = max(0, expected)
        reportActivity(records[index])
        if Date().timeIntervalSince(lastProgressSave) >= 1 {
            lastProgressSave = Date()
            persist()
        }
    }

    // MARK: - Application and background session lifecycle

    func handleBackgroundEvents(completionHandler: @escaping () -> Void) {
        backgroundCompletionHandlers.append(completionHandler)
    }

    /// System transfers continue independently. App-owned streams continue only
    /// while a granted continued-processing task supplies background execution.
    func applicationDidEnterBackground() {
        guard !applicationIsInBackground else { return }
        applicationIsInBackground = true
        if execution?.isActive != true { pauseCompatibilityDownloads() }
        persist()
    }

    private func pauseCompatibilityDownloads(reportActivity: Bool = true) {
        executionRecords.removeAll()
        for index in records.indices where records[index].phase == .downloading && records[index].transport == .foreground {
            records[index].phase = .paused
            let id = records[index].id
            streams[id]?.pause()
            // An expired system activity already presents the interruption.
            // Do not create a replacement activity after the user cancels it.
            if reportActivity { activities?.recordChanged(records[index]) }
        }
        persist()
    }

    func applicationDidBecomeActive() {
        applicationIsInBackground = false
        guard !restoring else { return }
        beginCompatibilityExecution()
        resumePausedTransfers()
        persist()
        pump()
    }

    private func resumePausedTransfers() {
        for index in records.indices where records[index].phase == .paused {
            let id = records[index].id
            if records[index].attemptID == nil {
                records[index].phase = .queued
            } else if operations[id] != nil {
                records[index].phase = .downloading
                streams[id]?.resume()
            } else if records[index].transport == .background, let attempt = records[index].attemptID {
                records[index].phase = .downloading
                background?.resume(BackgroundDownloadIdentity(recordID: id, attemptID: attempt))
            }
            reportActivity(records[index])
        }
    }

    /// Called at launch and on foreground entry; never blindly restarts a system task.
    func refreshBackgroundTransfers() async {
        guard background != nil, !restoring else { return }
        restoring = true
        await restoreBackgroundTransfers()
    }

    // MARK: - System transfer restoration

    private func restoreBackgroundTransfers() async {
        guard let background else { return }
        let transfers = await background.transfers()
        var active = Set<UUID>()
        for transfer in transfers {
            guard let identity = transfer.identity, matches(identity),
                  let index = records.firstIndex(where: { $0.id == identity.recordID }),
                  transfer.url == CatalogClient.secureURL(records[index].remoteURL) else {
                background.cancel(taskID: transfer.taskID)
                continue
            }
            active.insert(identity.attemptID)
            records[index].phase = transfer.isSuspended ? .paused : .downloading
            if transfer.isSuspended && !applicationIsInBackground {
                background.resume(identity)
                records[index].phase = .downloading
            }
            records[index].received = max(0, transfer.received)
            records[index].expected = max(0, transfer.expected)
        }
        for index in records.indices where records[index].phase.isActive {
            // An in-process compatibility transfer has no nsurlsessiond task.
            // Foreground entry must not mark that live operation interrupted.
            if operations[records[index].id] != nil { continue }
            if [.queued, .paused].contains(records[index].phase) && records[index].attemptID == nil { continue }
            guard let attempt = records[index].attemptID, active.contains(attempt) else {
                // A process can terminate just after a validated IPA was moved but
                // before its completion manifest reached disk. Recover that file.
                if records[index].attemptID != nil,
                   let file = packageFiles(records[index].id).first(where: { (try? validateSignature($0)) != nil }),
                   (try? completeRecord(records[index].id, destination: file)) != nil { continue }
                // Force-quitting cancels OS transfers. Legacy foreground tasks also
                // have no surviving system task. Preserve history and offer Retry.
                records[index].phase = .failed
                records[index].error = String(localized: "Download interrupted. Tap Retry to download again.")
                resolve(records[index].id, result: .failure(InstallerError.invalidDownload))
                continue
            }
        }
        restoring = false
        if !applicationIsInBackground { resumePausedTransfers() }
        persist()
        activities?.reconcile(records.filter { !isUsingContinuedExecution($0) })
        pump()
    }

    // MARK: - Background completion and fallback

    private func matches(_ identity: BackgroundDownloadIdentity) -> Bool {
        records.contains { $0.id == identity.recordID && $0.attemptID == identity.attemptID && $0.phase.isActive }
    }

    private func finishBackground(_ identity: BackgroundDownloadIdentity, temporary: URL, response: URLResponse?) {
        guard matches(identity) else { return }
        do { try saveDownload(identity.recordID, temporary: temporary, response: response) }
        catch { failBackground(identity, error: error) }
        persist()
    }

    private func failBackground(_ identity: BackgroundDownloadIdentity, error: Error) {
        guard matches(identity), let index = records.firstIndex(where: { $0.id == identity.recordID }) else { return }
        if records[index].transport != .foreground, DownloadFailure.allowsCompatibilityTransfer(error) {
            // Invalidate the old identity before cancelling: its late callbacks
            // must not fail or complete the replacement attempt.
            records[index].attemptID = nil
            records[index].transport = .foreground
            records[index].phase = applicationIsInBackground && execution?.isActive != true ? .paused : .queued
            records[index].received = 0
            records[index].expected = 0
            records[index].error = nil
            lastProgress[identity.recordID] = nil
            background?.cancel(identity)
            activities?.remove(identity.recordID)
            persist()
            pump()
            return
        }
        records[index].phase = .failed
        records[index].error = DownloadFailure.message(error)
        reportActivity(records[index])
        resolve(identity.recordID, result: .failure(error))
        persist()
    }

    // MARK: - Package validation and file persistence

    private func saveDownload(_ id: UUID, temporary: URL, response: URLResponse?) throws {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].phase.isActive else {
            throw CancellationError()
        }
        // Background URLSession follows redirects itself. ATS enforces HTTPS in
        // transit; validate the final URL too before retaining or installing a file.
        guard let http = response as? HTTPURLResponse, let url = http.url,
              CatalogClient.secureURL(url.absoluteString) != nil else { throw InstallerError.invalidDownload }
        guard (200..<300).contains(http.statusCode) else { throw DownloadResponseError.httpStatus(http.statusCode) }
        try validateSignature(temporary)
        let format = AppPackageFormat.forDownload(records[index].remoteURL, response: http)
        let destination = directory.appendingPathComponent(id.uuidString + "." + format.rawValue)
        try removePackageFiles(id)
        try FileManager.default.moveItem(at: temporary, to: destination)
        try completeRecord(id, destination: destination)
        if storageError == nil { sound(.downloadFinished) }
    }

    private func packageFiles(_ id: UUID) -> [URL] {
        AppPackageFormat.allCases.map { directory.appendingPathComponent(id.uuidString + "." + $0.rawValue) }
    }

    private func removePackageFiles(_ id: UUID) throws {
        for file in packageFiles(id) where FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    private func validateSignature(_ file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard try handle.read(upToCount: 4) == Data([0x50, 0x4B, 0x03, 0x04]) else { throw InstallerError.invalidDownload }
    }

    private func completeRecord(_ id: UUID, destination: URL) throws {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].phase.isActive else {
            throw CancellationError()
        }
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                              ofItemAtPath: destination.path)
        records[index].filename = destination.lastPathComponent
        records[index].phase = .completed
        records[index].error = nil
        records[index].received = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? records[index].received
        records[index].expected = records[index].received
        reportActivity(records[index])
        persist()
        resolve(id, result: .success(destination))
    }

    // MARK: - Waiter resolution and history persistence

    private func beginCompatibilityExecution() {
        guard !applicationIsInBackground, execution?.isActive != true,
              let first = records.first(where: { $0.transport == .foreground && $0.phase.isActive }),
              execution?.begin(name: first.name) == true else { return }
        executionRecords = Set(records.filter { $0.transport == .foreground && $0.phase.isActive }.map(\.id))
        for id in executionRecords { activities?.remove(id) }
    }

    private func isUsingContinuedExecution(_ record: DownloadRecord) -> Bool {
        execution?.isActive == true && record.transport == .foreground && executionRecords.contains(record.id)
    }

    private func reportActivity(_ record: DownloadRecord) {
        guard execution?.isActive == true, record.transport == .foreground else {
            activities?.recordChanged(record)
            return
        }
        executionRecords.insert(record.id)
        let batch = records.filter { executionRecords.contains($0.id) }
        func sum(_ values: [Int64]) -> Int64 {
            values.reduce(0) { total, value in
                let result = total.addingReportingOverflow(max(0, value))
                return result.overflow ? .max : result.partialValue
            }
        }
        let received = sum(batch.map(\.received))
        let expected = batch.contains { $0.phase.isActive && $0.expected <= 0 } ? 0 : sum(batch.map(\.expected))
        execution?.update(received: received, expected: expected,
            name: batch.first(where: { $0.phase.isActive })?.name ?? record.name)
        if !records.contains(where: { $0.transport == .foreground && $0.phase.isActive }) {
            execution?.finish(success: batch.allSatisfy { $0.phase == .completed })
            executionRecords.removeAll()
        }
    }

    private func resolve(_ id: UUID, result: Result<URL, Error>) {
        pendingStartSounds.remove(id)
        for waiter in waiters.removeValue(forKey: id) ?? [] { waiter.resume(with: result) }
    }

    private func persist() {
        do {
            try JSONEncoder().encode(records).write(to: directory.appendingPathComponent("history.json"), options: .atomic)
            storageError = nil
        } catch { storageError = error.localizedDescription }
    }
}
