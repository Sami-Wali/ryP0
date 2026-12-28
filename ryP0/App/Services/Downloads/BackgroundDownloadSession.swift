import Foundation

// MARK: - System background download session

/// A fresh attempt ID prevents callbacks from a cancelled transfer changing a retry.
struct BackgroundDownloadIdentity: Equatable, Hashable {
    let recordID: UUID
    let attemptID: UUID
    var taskDescription: String { recordID.uuidString + "/" + attemptID.uuidString }
    init(recordID: UUID, attemptID: UUID) {
        self.recordID = recordID; self.attemptID = attemptID
    }
    init?(_ description: String?) {
        let parts = description?.split(separator: "/") ?? []
        guard parts.count == 2, let record = UUID(uuidString: String(parts[0])),
              let attempt = UUID(uuidString: String(parts[1])) else { return nil }
        self.init(recordID: record, attemptID: attempt)
    }
}

// MARK: - Restored transfer snapshot

struct BackgroundTransfer {
    let taskID: Int
    let identity: BackgroundDownloadIdentity?
    let url: URL?
    let received: Int64
    let expected: Int64
    var isSuspended = false
}

// MARK: - System transport contract

@MainActor
protocol BackgroundDownloading: AnyObject {
    var onProgress: ((BackgroundDownloadIdentity, Int64, Int64) -> Void)? { get set }
    var onFinished: ((BackgroundDownloadIdentity, URL, URLResponse?) -> Void)? { get set }
    var onFailure: ((BackgroundDownloadIdentity, Error) -> Void)? { get set }
    var onEventsFinished: (() async -> Void)? { get set }
    func transfers() async -> [BackgroundTransfer]
    func start(_ url: URL, identity: BackgroundDownloadIdentity)
    func pause(_ identity: BackgroundDownloadIdentity)
    func resume(_ identity: BackgroundDownloadIdentity)
    func cancel(_ identity: BackgroundDownloadIdentity)
    func cancel(taskID: Int)
}

// MARK: - Background session implementation

/// One system-owned session per app variant. No completion-handler download tasks:
/// delegates are required for transfers that survive process suspension/termination.
@MainActor
final class BackgroundDownloadSession: NSObject, BackgroundDownloading, URLSessionDownloadDelegate {
    static var identifier: String { (Bundle.main.bundleIdentifier ?? "com.ry0.ryP0") + ".downloads.v1" }
    var onProgress: ((BackgroundDownloadIdentity, Int64, Int64) -> Void)?
    var onFinished: ((BackgroundDownloadIdentity, URL, URLResponse?) -> Void)?
    var onFailure: ((BackgroundDownloadIdentity, Error) -> Void)?
    var onEventsFinished: (() async -> Void)?
    private var tasks: [Int: URLSessionDownloadTask] = [:]
    private lazy var session = URLSession(configuration: Self.configuration(), delegate: self, delegateQueue: .main)

    // MARK: - System session configuration

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.background(withIdentifier: identifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.waitsForConnectivity = true
        config.allowsCellularAccess = true
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 7 * 24 * 60 * 60
        config.httpMaximumConnectionsPerHost = 3
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return config
    }

    // MARK: - Transfer discovery and controls

    func transfers() async -> [BackgroundTransfer] {
        let all = await session.allTasks
        tasks = Dictionary(uniqueKeysWithValues: all.compactMap { task in
            (task as? URLSessionDownloadTask).map { (task.taskIdentifier, $0) }
        })
        return all.map {
            BackgroundTransfer(taskID: $0.taskIdentifier, identity: BackgroundDownloadIdentity($0.taskDescription),
                               url: $0.originalRequest?.url, received: $0.countOfBytesReceived,
                               expected: $0.countOfBytesExpectedToReceive, isSuspended: $0.state == .suspended)
        }
    }

    func start(_ url: URL, identity: BackgroundDownloadIdentity) {
        let task = session.downloadTask(with: url)
        task.taskDescription = identity.taskDescription
        tasks[task.taskIdentifier] = task
        task.resume()
    }

    func pause(_ identity: BackgroundDownloadIdentity) {
        for task in tasks.values where task.taskDescription == identity.taskDescription && task.state == .running {
            task.suspend()
        }
    }

    func resume(_ identity: BackgroundDownloadIdentity) {
        for task in tasks.values where task.taskDescription == identity.taskDescription && task.state == .suspended {
            task.resume()
        }
    }

    func cancel(_ identity: BackgroundDownloadIdentity) {
        for task in tasks.values where task.taskDescription == identity.taskDescription { task.cancel() }
    }
    func cancel(taskID: Int) { tasks[taskID]?.cancel() }

    // MARK: - URL session delegate events

    // The explicitly serial main delegate queue lets us consume the temporary file
    // synchronously, before URLSession removes it, and serialize with UI deletions.
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                               didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated {
            guard let identity = BackgroundDownloadIdentity(downloadTask.taskDescription) else { return }
            onFinished?(identity, location, downloadTask.response)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                               didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                               totalBytesExpectedToWrite: Int64) {
        MainActor.assumeIsolated {
            guard let identity = BackgroundDownloadIdentity(downloadTask.taskDescription) else { return }
            onProgress?(identity, totalBytesWritten, totalBytesExpectedToWrite)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated {
            tasks[task.taskIdentifier] = nil
            if let error, let identity = BackgroundDownloadIdentity(task.taskDescription) {
                onFailure?(identity, error)
            }
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in await onEventsFinished?() }
    }
}
