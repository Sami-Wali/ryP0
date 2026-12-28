import BackgroundTasks
import UIKit

// MARK: - Execution for app-owned compatibility downloads

@MainActor
protocol DownloadBackgroundExecuting: AnyObject {
    var isActive: Bool { get }
    var onExpiration: (() -> Void)? { get set }
    func begin(name: String) -> Bool
    func update(received: Int64, expected: Int64, name: String)
    func finish(success: Bool)
}

enum DownloadBackgroundExecution {
    @MainActor static func make() -> DownloadBackgroundExecuting? {
        guard !LiveContainerSession.current.isHosted else { return nil }
        if #available(iOS 26.0, *) { return ContinuedDownloadExecution() }
        return nil
    }
}

/// A user-started compatibility queue needs actual execution time, not just a
/// Live Activity. The system supplies its own progress activity for this task.
@available(iOS 26.0, *)
@MainActor
private final class ContinuedDownloadExecution: DownloadBackgroundExecuting {
    private(set) var isActive = false
    var onExpiration: (() -> Void)?
    private var identifier: String?
    private var task: BGContinuedProcessingTask?
    private var received: Int64 = 0
    private var expected: Int64 = 0
    private var name = ""

    func begin(name: String) -> Bool {
        if isActive { return true }
        guard UIApplication.shared.applicationState == .active,
              let bundle = Bundle.main.bundleIdentifier else { return false }
        let identifier = bundle + ".downloads.continued." + UUID().uuidString
        // Each concrete ID is registered once. Continued-processing handlers
        // may be registered after launch; the plist permits this prefix.
        guard BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main, launchHandler: { [weak self] task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                guard let self else {
                    task.setTaskCompleted(success: false)
                    return
                }
                self.accept(task, identifier: identifier)
            }
        }) else { return false }
        self.identifier = identifier
        self.name = String(name.prefix(100))
        received = 0
        expected = 0
        isActive = true
        let request = BGContinuedProcessingTaskRequest(identifier: identifier,
            title: String(localized: "Downloading"), subtitle: self.name)
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
            return true
        } catch {
            finish(success: false)
            return false
        }
    }

    func update(received: Int64, expected: Int64, name: String) {
        self.received = max(0, received)
        self.expected = max(0, expected)
        let name = String(name.prefix(100))
        if self.name != name {
            self.name = name
            task?.updateTitle(String(localized: "Downloading"), subtitle: name)
        }
        updateProgress()
    }

    func finish(success: Bool) {
        let task = task, identifier = identifier
        self.task = nil
        self.identifier = nil
        isActive = false
        if let task {
            if success {
                task.progress.totalUnitCount = max(1, received)
                task.progress.completedUnitCount = task.progress.totalUnitCount
            }
            task.expirationHandler = nil
            task.setTaskCompleted(success: success)
        } else if let identifier {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        }
    }

    private func accept(_ task: BGContinuedProcessingTask, identifier: String) {
        guard isActive, self.identifier == identifier else {
            task.setTaskCompleted(success: false)
            return
        }
        self.task = task
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                guard let self, self.identifier == identifier else { return }
                self.finish(success: false)
                self.onExpiration?()
            }
        }
        task.updateTitle(String(localized: "Downloading"), subtitle: name)
        updateProgress()
    }

    private func updateProgress() {
        task?.progress.totalUnitCount = expected > 0 ? expected : -1
        task?.progress.completedUnitCount = received
    }
}
