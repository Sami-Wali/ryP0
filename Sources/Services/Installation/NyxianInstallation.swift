import Combine
import Foundation

// MARK: - Nyxian installation progress

@MainActor
final class NyxianInstallation: ObservableObject, Identifiable {
    let id = UUID()
    let name: String
    private let downloadURL: String
    private let version: String
    private let channel: String?
    private let iconURL: String?
    private static var activeID: UUID?
    @Published private(set) var phase = String(localized: "Downloading IPA…")
    @Published private(set) var received: Int64 = 0
    @Published private(set) var expected: Int64 = 0
    @Published private(set) var finished = false
    @Published private(set) var accepted = false
    @Published private(set) var installing = false
    @Published private(set) var message: String?
    @Published private(set) var file: URL?
    private var started = false
    private var operation: Task<Void, Never>?

    // MARK: - Initialization

    init(url: String, name: String, version: String = "", channel: String? = nil, iconURL: String? = nil) {
        self.downloadURL = url; self.name = name
        self.version = version; self.channel = channel; self.iconURL = iconURL
    }

    // MARK: - Installation lifecycle

    func start() {
        guard !started else { return }
        started = true
        operation = Task { await run() }
    }

    func cancelDownload() { if !installing { operation?.cancel() } }

    // MARK: - Download and host handoff

    private func run() async {
        guard Self.activeID == nil, !NyxianRuntime.isBusy else {
            message = InstallerError.nyxianBusy.localizedDescription
            phase = String(localized: "Installer busy")
            finished = true
            return
        }
        Self.activeID = id
        defer { Self.activeID = nil; finished = true }
        do {
            let file = try await InstallerClient.prepareIPAForNyxian(downloadURL, name: name, version: version,
                                                                     channel: channel, iconURL: iconURL) { [weak self] received, expected in
                Task { @MainActor [weak self] in
                    guard let self, !self.installing, !self.finished else { return }
                    self.received = received
                    self.expected = expected
                }
            }
            self.file = file
            try Task.checkCancellation()
            installing = true
            phase = String(localized: "Installing in Nyxian…")
            try await NyxianRuntime.install(file)
            accepted = true
            phase = String(localized: "IPA accepted by Nyxian")
            message = String(localized: "Check Nyxian's Applications screen. This runtime path does not perform the host importer's signing step; if the app cannot launch, import the saved IPA there.")
        } catch {
            phase = Task.isCancelled ? String(localized: "Download cancelled") : String(localized: "Could not finish installation")
            message = Task.isCancelled ? nil : error.localizedDescription
        }
    }
}
