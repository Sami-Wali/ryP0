import AVFoundation
import Combine
import Foundation

protocol BackgroundMusicPlaying: AnyObject {
    var numberOfLoops: Int { get set }
    var volume: Float { get set }
    func play() -> Bool
    func pause()
    func stop()
}

extension AVAudioPlayer: BackgroundMusicPlaying {}

@MainActor final class BackgroundMusicStore: ObservableObject {
    static let shared = BackgroundMusicStore()
    static let preferenceKey = "ryp0.native.backgroundMusic"

    @Published private(set) var tracks: [BackgroundMusicTrack] = []
    @Published private(set) var selection: BackgroundMusicSelection
    @Published private(set) var isImporting = false
    @Published var errorMessage: String?

    private let library: BackgroundMusicLibrary
    private let defaults: UserDefaults
    private let defaultTrackURL: URL?
    private let makePlayer: (URL) throws -> BackgroundMusicPlaying
    private let activateSession: () throws -> Void
    private let deactivateSession: () -> Void
    private var player: BackgroundMusicPlaying?
    private var loadedURL: URL?
    private var isAppActive = false
    private var isInterrupted = false
    private var observers = Set<AnyCancellable>()

    var selectedTitle: String {
        switch selection {
        case .defaultMusic: String(localized: "Default")
        case .none: String(localized: "None")
        case .imported(let id): tracks.first { $0.id == id }?.title ?? String(localized: "Default")
        }
    }

    init(library: BackgroundMusicLibrary = .appLibrary, defaults: UserDefaults = .standard,
         defaultTrackURL: URL? = Bundle.main.url(forResource: "DefaultMusic", withExtension: "mp3"),
         makePlayer: @escaping (URL) throws -> BackgroundMusicPlaying = { try BackgroundMusicStore.makeAudioPlayer(for: $0) },
         activateSession: @escaping () throws -> Void = {
             let session = AVAudioSession.sharedInstance()
             // Ambient music respects the silent switch and mixes with other audio.
             try session.setCategory(.ambient, mode: .default)
             try session.setActive(true)
         },
         deactivateSession: @escaping () -> Void = {
             try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
         }, observeNotifications: Bool = true) {
        self.library = library
        self.defaults = defaults
        self.defaultTrackURL = defaultTrackURL
        self.makePlayer = makePlayer
        self.activateSession = activateSession
        self.deactivateSession = deactivateSession
        selection = BackgroundMusicSelection(storedValue: defaults.string(forKey: Self.preferenceKey))
        reloadTracks()

        if observeNotifications {
            NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                .sink { [weak self] notification in
                    let type = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
                    let options = (notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
                    Task { @MainActor [weak self] in
                        if type == AVAudioSession.InterruptionType.began.rawValue {
                            self?.interruptionBegan()
                        } else if type == AVAudioSession.InterruptionType.ended.rawValue {
                            self?.interruptionEnded(shouldResume: AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume))
                        }
                    }
                }.store(in: &observers)
            NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
                .sink { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.player = nil
                        self?.loadedURL = nil
                        self?.isInterrupted = false
                        self?.updatePlayback()
                    }
                }.store(in: &observers)
        }
    }

    func reloadTracks() {
        do { tracks = try library.tracks() }
        catch { errorMessage = error.localizedDescription }
        if case .imported(let id) = selection, !tracks.contains(where: { $0.id == id }) {
            select(.defaultMusic)
        }
    }

    func select(_ selection: BackgroundMusicSelection) {
        if case .imported(let id) = selection, !tracks.contains(where: { $0.id == id }) { return }
        self.selection = selection
        defaults.set(selection.storedValue, forKey: Self.preferenceKey)
        errorMessage = nil
        isInterrupted = false
        updatePlayback()
    }

    func importMP3(from url: URL) async {
        guard !isImporting else { return }
        isImporting = true
        defer { isImporting = false }
        do {
            let library = library
            let track = try await Task.detached(priority: .userInitiated) {
                try library.importMP3(from: url)
            }.value
            reloadTracks()
            select(.imported(track.id))
        } catch { errorMessage = error.localizedDescription }
    }

    func setAppActive(_ active: Bool) {
        guard active != isAppActive else { return }
        isAppActive = active
        if active {
            // iOS does not always send an interruption-ended notification.
            // A foreground return gives the selected sound a fresh session.
            isInterrupted = false
            reloadTracks()
        }
        updatePlayback()
    }

    func interruptionBegan() {
        isInterrupted = true
        player?.pause()
    }

    func interruptionEnded(shouldResume: Bool) {
        guard isInterrupted else { return }
        isInterrupted = !shouldResume
        updatePlayback()
    }

    /// A container guest can read its files while the system's audio service
    /// cannot reopen that guest URL. Supplying the bytes avoids that handoff.
    nonisolated static func makeAudioPlayer(for url: URL, hosted: Bool = LiveContainerSession.current.isHosted) throws -> AVAudioPlayer {
        if !hosted,
           let audio = try? AVAudioPlayer(contentsOf: url), audio.prepareToPlay() {
            return audio
        }
        let audio = try AVAudioPlayer(data: Data(contentsOf: url, options: .mappedIfSafe), fileTypeHint: AVFileType.mp3.rawValue)
        guard audio.prepareToPlay() else { throw MusicError.playbackFailed }
        return audio
    }

    private func updatePlayback() {
        guard selection != .none else {
            player?.stop()
            player = nil
            loadedURL = nil
            deactivateSession()
            return
        }
        guard isAppActive, !isInterrupted else {
            player?.pause()
            if !isAppActive { deactivateSession() }
            return
        }
        let url: URL?
        switch selection {
        case .defaultMusic: url = defaultTrackURL
        case .none: url = nil
        case .imported(let id): url = library.directory.appendingPathComponent(id)
        }
        do {
            guard let url else { throw MusicError.playbackFailed }
            // Configure the session before preparing the player. Session
            // failures (e.g. a call taking audio priority) are not corrupt files.
            do { try activateSession() }
            catch { throw MusicError.sessionUnavailable }
            if loadedURL != url || player?.play() != true {
                // A player can become unusable while its audio session is
                // suspended. Recreate it once if it cannot resume.
                player?.stop()
                let next = try makePlayer(url)
                next.numberOfLoops = -1
                next.volume = 0.3
                player = next
                loadedURL = url
                guard next.play() else { throw MusicError.playbackFailed }
            }
            errorMessage = nil
        } catch {
            player?.stop()
            player = nil
            loadedURL = nil
            deactivateSession()
            errorMessage = (error as? MusicError ?? .playbackFailed).localizedDescription
        }
    }
}
