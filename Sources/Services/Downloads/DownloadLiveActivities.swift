import ActivityKit
import ObjectiveC
import UIKit

// MARK: - Download Live Activity lifecycle

@MainActor
protocol DownloadActivityManaging: AnyObject {

    // MARK: - Progress and phase updates

    func recordChanged(_ record: DownloadRecord)

    // MARK: - Activity removal and reconciliation

    func remove(_ id: UUID)
    func reconcile(_ records: [DownloadRecord])
    func flush() async
}

// MARK: - Activity lifecycle manager

@MainActor
final class DownloadLiveActivities: DownloadActivityManaging {
    private var activities: [UUID: Activity<DownloadActivityAttributes>] = [:]
    private var requested = Set<UUID>()
    private var lastUpdates: [UUID: Date] = [:]
    private var lastPhases: [UUID: DownloadPhase] = [:]
    private var pending: Task<Void, Never>?
    private let isRyC0Guest = LiveContainerSession.current.hostInstaller == .ryC0
    private var guestAttempts: [UUID: UUID] = [:]

    func recordChanged(_ record: DownloadRecord) {
        guard let attempt = record.attemptID else { return }
        let state = DownloadActivityAttributes.ContentState(phase: record.phase,
                                                           received: max(0, record.received), expected: max(0, record.expected))
        if isRyC0Guest {
            relay(record, attempt: attempt, state: state)
            return
        }
        let staleDate: Date? = record.phase == .paused ? nil : Date().addingTimeInterval(120)
        var activity = activities[attempt] ?? Activity<DownloadActivityAttributes>.activities.first {
            $0.attributes.attemptID == attempt && $0.attributes.recordID == record.id
        }
        if activity == nil, record.phase.isActive, !requested.contains(attempt),
           UIApplication.shared.applicationState == .active, ActivityAuthorizationInfo().areActivitiesEnabled {
            // A dismissed activity must not be recreated on every progress callback.
            requested.insert(attempt)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            let accent = AppAccent(rawValue: UserDefaults.standard.string(forKey: "ryp0.native.accent") ?? "") ?? .blue
            UIColor(accent.color).getRed(&r, green: &g, blue: &b, alpha: &a)
            let scheme = "ryp0"
            let attributes = DownloadActivityAttributes(recordID: record.id, attemptID: attempt,
                name: String(record.name.prefix(100)), version: String(record.displayVersion.prefix(40)),
                urlScheme: scheme, red: Double(r), green: Double(g), blue: Double(b))
            activity = try? Activity.request(attributes: attributes,
                content: ActivityContent(state: state, staleDate: staleDate), pushType: nil)
        }
        guard let activity, activity.activityState == .active || activity.activityState == .stale else { return }
        activities[attempt] = activity
        if record.phase.isActive {
            // Pause and resume must reach the Lock Screen even directly after a progress update.
            guard lastPhases[attempt] != record.phase
                || Date().timeIntervalSince(lastUpdates[attempt] ?? .distantPast) >= 2 else { return }
            lastUpdates[attempt] = Date()
            lastPhases[attempt] = record.phase
            schedule { await activity.update(ActivityContent(state: state, staleDate: staleDate)) }
        } else {
            activities[attempt] = nil
            lastUpdates[attempt] = nil
            lastPhases[attempt] = nil
            schedule {
                await activity.end(ActivityContent(state: state, staleDate: nil),
                    dismissalPolicy: record.phase == .cancelled ? .immediate : .after(Date().addingTimeInterval(120)))
            }
        }
    }

    func remove(_ id: UUID) {
        if let attempt = guestAttempts.removeValue(forKey: id) {
            endRelay(attempt)
        }
        for activity in Activity<DownloadActivityAttributes>.activities where activity.attributes.recordID == id {
            activities[activity.attributes.attemptID] = nil
            lastUpdates[activity.attributes.attemptID] = nil
            lastPhases[activity.attributes.attemptID] = nil
            schedule { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func reconcile(_ records: [DownloadRecord]) {
        for activity in Activity<DownloadActivityAttributes>.activities {
            guard let record = records.first(where: {
                $0.id == activity.attributes.recordID && $0.attemptID == activity.attributes.attemptID
            }) else {
                schedule { await activity.end(nil, dismissalPolicy: .immediate) }
                continue
            }
            recordChanged(record)
        }
        for record in records where record.phase.isActive { recordChanged(record) }
    }

    private func relay(_ record: DownloadRecord, attempt: UUID, state: DownloadActivityAttributes.ContentState) {
        if let previous = guestAttempts[record.id], previous != attempt {
            endRelay(previous)
        }
        guard record.phase.isActive else {
            endRelay(attempt)
            guestAttempts[record.id] = nil
            return
        }
        guard lastPhases[attempt] != record.phase
            || Date().timeIntervalSince(lastUpdates[attempt] ?? .distantPast) >= 2 else { return }
        let title = String(record.name.prefix(100))
        var payload: [String: Any] = ["id": attempt.uuidString, "title": title, "detail": state.status]
        if let fraction = state.fraction { payload["progress"] = fraction }
        Self.publish(payload)
        guestAttempts[record.id] = attempt
        lastUpdates[attempt] = Date()
        lastPhases[attempt] = record.phase
    }

    private func endRelay(_ attempt: UUID) {
        Self.publish(["id": attempt.uuidString])
        lastUpdates[attempt] = nil
        lastPhases[attempt] = nil
    }

    private static func publish(_ payload: [String: Any]) {
        let selector = NSSelectorFromString("publishGuestActivity:")
        guard let host = NSClassFromString("LCSharedUtils"),
              let method = class_getClassMethod(host, selector) else { return }
        typealias Publish = @convention(c) (AnyClass, Selector, NSDictionary) -> ObjCBool
        let publish = unsafeBitCast(method_getImplementation(method), to: Publish.self)
        _ = publish(host, selector, payload as NSDictionary)
    }

    // MARK: - Ordered ActivityKit updates

    // Serial updates ensure a late progress update cannot overwrite the final state.
    private func schedule(_ work: @escaping @MainActor () async -> Void) {
        let previous = pending
        pending = Task { await previous?.value; await work() }
    }
    func flush() async { await pending?.value }
}
