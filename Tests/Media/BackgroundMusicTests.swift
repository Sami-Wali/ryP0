import AVFoundation
import SwiftUI
import UIKit
import XCTest
@testable import ryP0

final class BackgroundMusicTests: XCTestCase {
    private var directory: URL!
    private var library: BackgroundMusicLibrary!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        library = BackgroundMusicLibrary(directory: directory.appendingPathComponent("Music"))
        suite = "ryp0-music-tests-\(UUID())"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: directory)
    }

    @MainActor func testButtonSoundsAreIndependentOfMusic() {
        XCTAssertTrue(ButtonSound.isEnabled(in: defaults))
        defaults.set("none", forKey: BackgroundMusicStore.preferenceKey)
        XCTAssertTrue(ButtonSound.isEnabled(in: defaults))
        defaults.set(false, forKey: ButtonSound.preferenceKey)
        defaults.set("default", forKey: BackgroundMusicStore.preferenceKey)
        XCTAssertFalse(ButtonSound.isEnabled(in: defaults))
    }

    func testPS3ChangesOnlyTapAndNavigation() throws {
        XCTAssertEqual(ButtonSound.selectedStyle(in: defaults), .ryp0)
        defaults.set("PS3", forKey: ButtonSound.styleKey)
        XCTAssertEqual(ButtonSound.selectedStyle(in: defaults), .ps3)
        let cursor = try XCTUnwrap(ButtonSound.ps3Cursor)
        let player = try AVAudioPlayer(data: cursor)
        XCTAssertEqual(player.duration, 0.039, accuracy: 0.001)
        for cue in ButtonSound.Cue.allCases {
            let selected = ButtonSound.wave(for: cue, style: .ps3)
            XCTAssertEqual(selected, cue == .tap || cue == .navigate ? cursor : ButtonSound.wave(for: cue))
        }
    }

    func testButtonTapIsAShortDecodableSound() throws {
        let waves = ButtonSound.Cue.allCases.map { ButtonSound.wave(for: $0) }
        XCTAssertEqual(Set(waves).count, waves.count)
        for (cue, wave) in zip(ButtonSound.Cue.allCases, waves) {
            let player = try AVAudioPlayer(data: wave, fileTypeHint: AVFileType.wav.rawValue)
            let maximum = cue == .downloadFinished ? 0.52 : 0.25
            XCTAssertTrue((0.04...maximum).contains(player.duration))
            XCTAssertEqual(player.numberOfChannels, 1)
            XCTAssertEqual(Array(wave.suffix(2)), [0, 0])
        }
    }

    func testImportedMP3IsAnIndependentCopyAndDuplicateNamesDoNotOverwrite() throws {
        let source = try sourceMP3()
        let bytes = try Data(contentsOf: source)
        let first = try library.importMP3(from: source)
        let second = try library.importMP3(from: source)
        XCTAssertEqual(first.title, "My Song")
        XCTAssertEqual(second.title, "My Song (2)")
        try FileManager.default.removeItem(at: source)
        XCTAssertEqual(try library.tracks(), [first, second].sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending })
        for track in [first, second] {
            let copy = library.directory.appendingPathComponent(track.id)
            XCTAssertEqual(try Data(contentsOf: copy), bytes)
            XCTAssertGreaterThan(try AVAudioPlayer(contentsOf: copy).duration, 0)
        }
    }

    func testInvalidImportsLeaveLibraryAndOriginalUntouched() throws {
        let invalid = directory.appendingPathComponent("Broken.mp3")
        let bytes = Data("This is not audio".utf8)
        try bytes.write(to: invalid)
        XCTAssertThrowsError(try library.importMP3(from: invalid))
        XCTAssertEqual(try Data(contentsOf: invalid), bytes)
        XCTAssertTrue(try library.tracks().isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: library.directory.path).isEmpty)

        let wrongType = directory.appendingPathComponent("Audio.txt")
        try bytes.write(to: wrongType)
        XCTAssertThrowsError(try library.importMP3(from: wrongType))
        XCTAssertTrue(try library.tracks().isEmpty)
    }

    @MainActor func testImportSelectsTrackAndRestoresItsRelativePathAfterRelaunch() async throws {
        let source = try sourceMP3()
        let store = makeStore()
        await store.importMP3(from: source)
        let track = try XCTUnwrap(store.tracks.first)
        XCTAssertEqual(store.selection, .imported(track.id))
        XCTAssertEqual(store.selectedTitle, "My Song")
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.isImporting)
        try FileManager.default.removeItem(at: source)
        let restored = makeStore()
        XCTAssertEqual(restored.tracks, [track])
        XCTAssertEqual(restored.selection, .imported(track.id))
        restored.select(.none)
        XCTAssertEqual(makeStore().selection, .none)
        XCTAssertEqual(makeStore().tracks, [track], "None must keep imported music available.")
    }

    @MainActor func testFailedImportKeepsCurrentSelection() async throws {
        let store = makeStore()
        store.select(.none)
        let broken = directory.appendingPathComponent("Broken.mp3")
        try Data("invalid".utf8).write(to: broken)
        await store.importMP3(from: broken)
        XCTAssertEqual(store.selection, .none)
        XCTAssertTrue(store.tracks.isEmpty)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(store.isImporting)
    }

    @MainActor func testRealBundledAudioPlaysFromURLAndFromGuestMemory() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "DefaultMusic", withExtension: "mp3"))
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.ambient, mode: .default)
        try session.setActive(true)
        defer { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
        for hosted in [false, true] {
            let audio = try BackgroundMusicStore.makeAudioPlayer(for: url, hosted: hosted)
            defer { audio.stop() }
            XCTAssertGreaterThan(audio.duration, 0)
            XCTAssertTrue(audio.play(), "Bundled sound must play in both file and container modes")
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertTrue(audio.isPlaying)
            XCTAssertGreaterThan(audio.currentTime, 0)
            audio.stop()
        }
    }

    @MainActor func testSessionFailurePreservesSelectionAndRecoversOnForeground() throws {
        enum SessionError: Error { case busy }
        var sessionAvailable = false
        var events: [String] = []
        let store = BackgroundMusicStore(library: library, defaults: defaults,
            defaultTrackURL: Bundle.main.url(forResource: "DefaultMusic", withExtension: "mp3"),
            makePlayer: { _ in events.append("player"); return MusicTestPlayer() },
            activateSession: {
                events.append("session")
                if !sessionAvailable { throw SessionError.busy }
            }, deactivateSession: {}, observeNotifications: false)
        store.setAppActive(true)
        XCTAssertEqual(events, ["session"], "Do not prepare a player before the session is ready")
        XCTAssertEqual(store.errorMessage, MusicError.sessionUnavailable.localizedDescription)
        XCTAssertEqual(store.selection, .defaultMusic)
        sessionAvailable = true
        store.setAppActive(false)
        store.setAppActive(true)
        XCTAssertEqual(events, ["session", "session", "player"])
        XCTAssertNil(store.errorMessage)
    }

    @MainActor func testLoopingPlaybackFollowsSelectionAppActivityAndInterruptions() throws {
        var players: [MusicTestPlayer] = []
        var playedURLs: [URL] = []
        let store = makeStore { url in
            let player = MusicTestPlayer()
            players.append(player)
            playedURLs.append(url)
            return player
        }
        XCTAssertEqual(store.selection, .defaultMusic)
        XCTAssertTrue(players.isEmpty)
        store.setAppActive(true)
        let builtIn = try XCTUnwrap(players.first)
        XCTAssertTrue(builtIn.isPlaying)
        XCTAssertEqual(builtIn.numberOfLoops, -1)
        store.setAppActive(false)
        XCTAssertFalse(builtIn.isPlaying)
        store.setAppActive(true)
        XCTAssertTrue(builtIn.isPlaying)
        XCTAssertEqual(players.count, 1, "Resume the same player after returning to ryP0.")

        store.interruptionBegan()
        XCTAssertFalse(builtIn.isPlaying)
        store.interruptionEnded(shouldResume: false)
        XCTAssertFalse(builtIn.isPlaying)
        store.interruptionEnded(shouldResume: true)
        XCTAssertTrue(builtIn.isPlaying)

        let track = try library.importMP3(from: sourceMP3())
        store.reloadTracks()
        store.select(.imported(track.id))
        XCTAssertFalse(builtIn.isPlaying)
        XCTAssertEqual(playedURLs.last, library.directory.appendingPathComponent(track.id))
        XCTAssertTrue(try XCTUnwrap(players.last).isPlaying)
        store.select(.none)
        XCTAssertTrue(players.allSatisfy { !$0.isPlaying })
        store.setAppActive(false)
        store.setAppActive(true)
        XCTAssertEqual(players.count, 2, "None must stay silent when the app becomes active.")
    }

    @MainActor func testForegroundRecoversWithoutAnInterruptionEndedNotification() throws {
        let player = MusicTestPlayer()
        let store = makeStore { _ in player }
        store.setAppActive(true)
        store.interruptionBegan()
        store.setAppActive(false)
        XCTAssertFalse(player.isPlaying)

        store.setAppActive(true)
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(store.selection, .defaultMusic)
        XCTAssertNil(store.errorMessage)
    }

    @MainActor func testForegroundRebuildsAPlayerThatCannotResume() throws {
        let suspended = MusicTestPlayer()
        let replacement = MusicTestPlayer()
        var creations = 0
        let store = makeStore { _ in
            creations += 1
            return creations == 1 ? suspended : replacement
        }
        store.setAppActive(true)
        store.setAppActive(false)
        suspended.canPlay = false
        store.setAppActive(true)

        XCTAssertEqual(creations, 2)
        XCTAssertTrue(replacement.isPlaying)
        XCTAssertEqual(replacement.numberOfLoops, -1)
        XCTAssertNil(store.errorMessage)
    }

    @MainActor func testRemovedImportedTrackFallsBackToBundledMusic() throws {
        let track = try library.importMP3(from: sourceMP3())
        let store = makeStore()
        store.select(.imported(track.id))
        try FileManager.default.removeItem(at: library.directory.appendingPathComponent(track.id))
        XCTAssertEqual(makeStore().selection, .defaultMusic)
        XCTAssertEqual(defaults.string(forKey: BackgroundMusicStore.preferenceKey), "default")
    }

    @MainActor func testMusicMenuShowsBuiltInOptionsAndSavedTrackAndSelectsNone() async throws {
        guard #available(iOS 17.4, *) else { throw XCTSkip("Menu activation requires iOS 17.4") }
        let store = makeStore()
        await store.importMP3(from: try sourceMP3())
        let host = UIHostingController(rootView: NavigationStack {
            Form { BackgroundMusicMenu(music: store, controlColor: .blue) }
        })
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(300))
        host.view.layoutIfNeeded()
        let trigger = try XCTUnwrap(descendants(host.view).compactMap { $0 as? UIButton }
            .first { $0.menu != nil })
        trigger.performPrimaryAction()
        try await Task.sleep(for: .milliseconds(500))
        defer { trigger.interactions.compactMap { $0 as? UIContextMenuInteraction }.first?.dismissMenu() }
        let actions = actions(in: try XCTUnwrap(trigger.menu))
        XCTAssertEqual(actions.map(\.title), [String(localized: "Default"), String(localized: "None"),
                                              String(localized: "Import MP3"), "My Song", String(localized: "Button Sounds"),
                                              "ryP0", "PS3"])
        let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Appearance music menu"
        attachment.lifetime = .keepAlways
        add(attachment)
        try image.pngData()?.write(to: URL(fileURLWithPath: "/tmp/ryp0-music-menu.png"))
        let none = try XCTUnwrap(actions.first { $0.title == String(localized: "None") })
        let selection = UIButton(type: .system)
        selection.addAction(none, for: .touchUpInside)
        selection.sendActions(for: .touchUpInside)
        XCTAssertEqual(store.selection, .none)
    }

    @MainActor func testSoundMenuRendersSoundLabelAndPreservesFullTitleForAccessibility() async throws {
        let store = makeStore()
        let longTitle = "Hdjdjeksjskskisisjxnxnjcjcjfjdu"
        let source = directory.appendingPathComponent("\(longTitle).mp3")
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "DefaultMusic", withExtension: "mp3"))
        try FileManager.default.copyItem(at: bundled, to: source)
        await store.importMP3(from: source)
        XCTAssertEqual(store.selectedTitle, longTitle)

        let view = BackgroundMusicMenu(music: store, controlColor: .blue)
        let host = UIHostingController(rootView: view)
        host.view.layoutIfNeeded()
        XCTAssertEqual(store.selectedTitle, longTitle, "Underlying filename must remain unchanged.")
    }

    private func sourceMP3() throws -> URL {
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "DefaultMusic", withExtension: "mp3"))
        let source = directory.appendingPathComponent("My Song.MP3")
        try FileManager.default.copyItem(at: bundled, to: source)
        return source
    }

    @MainActor private func makeStore(
        makePlayer: @escaping (URL) throws -> BackgroundMusicPlaying = { _ in MusicTestPlayer() }
    ) -> BackgroundMusicStore {
        BackgroundMusicStore(library: library, defaults: defaults,
            defaultTrackURL: Bundle.main.url(forResource: "DefaultMusic", withExtension: "mp3"),
            makePlayer: makePlayer, activateSession: {}, deactivateSession: {}, observeNotifications: false)
    }

    @MainActor private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    @MainActor private func actions(in menu: UIMenu) -> [UIAction] {
        menu.children.flatMap { element -> [UIAction] in
            if let action = element as? UIAction { return [action] }
            if let menu = element as? UIMenu { return actions(in: menu) }
            return []
        }
    }
}

private final class MusicTestPlayer: BackgroundMusicPlaying {
    var numberOfLoops = 0
    var volume: Float = 1
    var canPlay = true
    private(set) var isPlaying = false
    func play() -> Bool { isPlaying = canPlay; return canPlay }
    func pause() { isPlaying = false }
    func stop() { isPlaying = false }
}
