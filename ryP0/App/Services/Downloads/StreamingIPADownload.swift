import Foundation

// MARK: - Foreground streaming download

/// Unlike URLSessionDownloadTask, this writes chunks directly into app-owned
/// storage. It never needs a CFNetworkDownload temporary file or an entire IPA
/// in memory, including inside a hosted app with a different home directory.
final class StreamingIPADownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let directory: URL
    private let configuration: URLSessionConfiguration
    private let progress: @Sendable (Int64, Int64) -> Void
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var handle: FileHandle?
    private var file: URL?
    private var response: URLResponse?
    private var received: Int64 = 0
    private var expected: Int64 = 0
    private var cancelled = false
    private var started = false
    private var paused = false

    // MARK: - Initialization and abandoned-file cleanup

    init(directory: URL, configuration: URLSessionConfiguration = .ephemeral,
         progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.directory = directory
        self.configuration = configuration
        self.progress = progress
    }

    /// Run once at app launch, before starting compatibility transfers. Only
    /// our generated regular files are disposable; preserve other files/links.
    static func removeAbandonedFiles(in directory: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return }
        for file in files where file.pathExtension == "part"
            && UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: - Pause and resume

    /// Keep the same request, partial file and awaiting caller alive. These
    /// controls also work before fetch creates its initially suspended task.
    func pause() {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled, !paused else { return }
        paused = true
        // URLSession suspend/resume calls are nestable. Only add a suspension
        // when a running task transitions into our paused state.
        if task?.state == .running { task?.suspend() }
    }

    func resume() {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled, paused else { return }
        paused = false
        if task?.state == .suspended { task?.resume() }
    }

    // MARK: - Transfer execution

    func fetch(_ url: URL) async throws -> (URL, URLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                guard !cancelled, !started else {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                started = true
                self.continuation = continuation
                do {
                    guard CatalogClient.secureURL(url.absoluteString) != nil else { throw DownloadResponseError.invalidResponse }
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let file = directory.appendingPathComponent(UUID().uuidString + ".part")
                    try Data().write(to: file, options: .withoutOverwriting)
                    self.file = file
                    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file.path)
                    handle = try FileHandle(forWritingTo: file)
                    configuration.timeoutIntervalForRequest = 120
                    configuration.timeoutIntervalForResource = 60 * 60 * 24
                    configuration.waitsForConnectivity = true
                    configuration.httpShouldSetCookies = false
                    configuration.httpCookieStorage = nil
                    configuration.urlCredentialStorage = nil
                    let queue = OperationQueue()
                    queue.maxConcurrentOperationCount = 1
                    let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
                    self.session = session
                    let task = session.dataTask(with: url)
                    self.task = task
                    if !paused { task.resume() }
                    lock.unlock()
                } catch {
                    lock.unlock()
                    finish(.failure(error))
                }
            }
        } onCancel: {
            self.lock.lock()
            self.cancelled = true
            self.lock.unlock()
            self.finish(.failure(CancellationError()))
        }
    }

    // MARK: - URL session delegate events

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        let secure = request.url.flatMap { CatalogClient.secureURL($0.absoluteString) } != nil
        completionHandler(secure ? request : nil)
        if !secure { finish(.failure(DownloadResponseError.invalidResponse)) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, let url = http.url,
              CatalogClient.secureURL(url.absoluteString) != nil else {
            completionHandler(.cancel)
            finish(.failure(DownloadResponseError.invalidResponse))
            return
        }
        guard (200..<300).contains(http.statusCode) else {
            completionHandler(.cancel)
            finish(.failure(DownloadResponseError.httpStatus(http.statusCode)))
            return
        }
        lock.lock()
        self.response = response
        expected = max(0, response.expectedContentLength)
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard continuation != nil, let handle else { lock.unlock(); return }
        do {
            try handle.write(contentsOf: data)
            received += Int64(data.count)
            let received = received, expected = expected
            lock.unlock()
            progress(received, expected)
        } catch {
            lock.unlock()
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)); return }
        lock.lock()
        let result: Result<(URL, URLResponse), Error>
        if let file, let response { result = .success((file, response)) }
        else { result = .failure(DownloadResponseError.invalidResponse) }
        lock.unlock()
        finish(result)
    }

    // MARK: - Streaming-file completion

    private func finish(_ result: Result<(URL, URLResponse), Error>) {
        lock.lock()
        guard let continuation else { lock.unlock(); return }
        self.continuation = nil
        let session = self.session, file = self.file
        self.session = nil
        task = nil
        var result = result
        do { try handle?.close() }
        catch { if case .success = result { result = .failure(error) } }
        handle = nil
        lock.unlock()
        session?.invalidateAndCancel()
        if case .failure = result, let file { try? FileManager.default.removeItem(at: file) }
        continuation.resume(with: result)
    }
}
