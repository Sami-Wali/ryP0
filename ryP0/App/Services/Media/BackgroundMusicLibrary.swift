import AVFoundation
import Foundation

struct BackgroundMusicTrack: Identifiable, Equatable, Sendable {
    // Keep paths relative: iOS can move the app's data container between launches.
    let id: String
    var title: String { (id as NSString).deletingPathExtension }
}

enum BackgroundMusicSelection: Equatable {
    case defaultMusic
    case none
    case imported(String)

    init(storedValue: String?) {
        if storedValue == "none" { self = .none }
        else if let storedValue, storedValue.hasPrefix("imported:") {
            self = .imported(String(storedValue.dropFirst("imported:".count)))
        } else { self = .defaultMusic }
    }

    var storedValue: String {
        switch self {
        case .defaultMusic: "default"
        case .none: "none"
        case .imported(let filename): "imported:" + filename
        }
    }
}

struct BackgroundMusicLibrary: Sendable {
    let directory: URL

    static var appLibrary: Self {
        Self(directory: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Music", isDirectory: true))
    }

    func tracks() throws -> [BackgroundMusicTrack] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
            .filter { $0.pathExtension.lowercased() == "mp3"
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .map { BackgroundMusicTrack(id: $0.lastPathComponent) }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    func importMP3(from source: URL) throws -> BackgroundMusicTrack {
        guard source.pathExtension.lowercased() == "mp3" else { throw MusicError.invalidMP3 }
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }

        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let staging = directory.appendingPathComponent(".\(UUID().uuidString).mp3")
        defer { try? files.removeItem(at: staging) }

        // File providers may need to download the original before it can be copied.
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            do { try files.copyItem(at: readable, to: staging) }
            catch { copyError = error }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }

        do {
            let audio = try AVAudioFile(forReading: staging)
            guard audio.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEGLayer3,
                  audio.length > 0 else { throw MusicError.invalidMP3 }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 4_096) else {
                throw MusicError.invalidMP3
            }
            try audio.read(into: buffer)
            guard buffer.frameLength > 0 else { throw MusicError.invalidMP3 }
        } catch { throw MusicError.invalidMP3 }

        let originalName = source.deletingPathExtension().lastPathComponent
        let name = originalName.hasPrefix(".") ? "Music " + originalName : originalName
        var destination = directory.appendingPathComponent(name + ".mp3")
        var suffix = 2
        while files.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent("\(name) (\(suffix)).mp3")
            suffix += 1
        }
        try files.moveItem(at: staging, to: destination)
        return BackgroundMusicTrack(id: destination.lastPathComponent)
    }
}

enum MusicError: LocalizedError {
    case invalidMP3
    case playbackFailed
    case sessionUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidMP3: String(localized: "Choose a valid MP3 audio file.")
        case .playbackFailed: String(localized: "This music could not be played. Try importing it again or choose another track.")
        case .sessionUnavailable: String(localized: "Sound is temporarily unavailable. Try again after the call or other audio activity ends.")
        }
    }
}
