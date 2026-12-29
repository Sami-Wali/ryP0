import AVFoundation
import SwiftUI

/// Serialize the short tap independently of the looping music player.
actor ButtonSound {
    static let preferenceKey = "ryp0.native.buttonSounds"
    static let styleKey = "ryp0.native.buttonSoundStyle"
    enum Style: String, CaseIterable, Sendable {
        case ryp0 = "ryP0"
        case ps3 = "PS3"
    }

    // XMB cursor sample: BeLikeBrett/XMB-Phoenix, assets/ps3/sounds/cursor.wav
    static let ps3Cursor = NSDataAsset(name: "PS3Cursor")?.data
    private static let shared = ButtonSound()
    enum Cue: CaseIterable, Sendable {
        case tap, navigate, favorite, unfavorite, downloadStarted, downloadFinished
    }

    private var players: [Cue: AVAudioPlayer] = [:]

    private var activeStyle: Style = .ryp0

    static func selectedStyle(in defaults: UserDefaults = .standard) -> Style {
        defaults.string(forKey: styleKey).flatMap(Style.init(rawValue:)) ?? .ryp0
    }

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: preferenceKey) as? Bool ?? true
    }

    static func play(_ cue: Cue = .tap) {
        guard isEnabled() else { return }
        let style = selectedStyle()
        Task { await shared.playCue(cue, style: style) }
    }

    private func playCue(_ cue: Cue, style: Style) {
        if activeStyle != style {
            players[.tap] = nil
            players[.navigate] = nil
            activeStyle = style
        }
        do {
            let session = AVAudioSession.sharedInstance()
            // Respect silent mode and mix with other apps even when music is off.
            if session.category != .ambient { try session.setCategory(.ambient) }
            if players[cue]?.isPlaying == true { return }
            try session.setActive(true)
            if players[cue] == nil {
                players[cue] = try AVAudioPlayer(data: Self.wave(for: cue, style: style), fileTypeHint: AVFileType.wav.rawValue)
            }
            players[cue]?.currentTime = 0
            if players[cue]?.play() != true { players[cue] = nil }
        } catch {
            players[cue] = nil
        }
    }

    // A short glassy tick, a rounded navigation pop and a reversible fifth.
    // Generate PCM once per player so hosted apps need no bundle file access.
    static func wave(for cue: Cue, style: Style = .ryp0) -> Data {
        if style == .ps3, cue == .tap || cue == .navigate, let ps3Cursor { return ps3Cursor }
        let rate = 24000
        let frames: Int
        switch cue {
        case .tap: frames = 1920
        case .navigate: frames = 2160
        case .favorite, .unfavorite: frames = 5040
        case .downloadStarted: frames = 5760
        case .downloadFinished: frames = 12240
        }
        var wave = Data()
        func write<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { wave.append(contentsOf: $0) }
        }
        wave.append(contentsOf: "RIFF".utf8)
        write(UInt32(36 + 2 * frames))
        wave.append(contentsOf: "WAVEfmt ".utf8)
        write(UInt32(16))
        write(UInt16(1)) // PCM, mono
        write(UInt16(1))
        write(UInt32(rate))
        write(UInt32(rate * 2))
        write(UInt16(2))
        write(UInt16(16))
        wave.append(contentsOf: "data".utf8)
        write(UInt32(frames * 2))
        func drop(_ t: Double, hz: Double, decay: Double, glide: Double) -> Double {
            guard t > 0 else { return 0 }
            let phase = 2 * Double.pi * (hz * t + glide * (1 - exp(-180 * t)))
            let body = sin(phase) + 0.17 * sin(phase * 2.03) * exp(-95 * t)
            return body * min(1, t * 750) * exp(-decay * t)
        }

        for frame in 0..<frames {
            let t = Double(frame) / Double(rate)
            let sample: Double
            switch cue {
            case .tap:
                sample = 0.82 * drop(t, hz: 1568, decay: 70, glide: 1.8)
                    + 0.78 * drop(t, hz: 784, decay: 62, glide: 0.6)
            case .downloadStarted:
                sample = 0.90 * drop(t, hz: 988, decay: 37, glide: 0.85)
                    + 0.95 * drop(t - 0.068, hz: 659, decay: 29, glide: 1.15)
                    + 0.32 * drop(t - 0.075, hz: 494, decay: 26, glide: 0.25)
            case .downloadFinished:
                sample = 0.82 * drop(t, hz: 659, decay: 22, glide: 0.24)
                    + 0.75 * drop(t - 0.076, hz: 831, decay: 21, glide: 0.18)
                    + 0.80 * drop(t - 0.152, hz: 988, decay: 14, glide: 0.12)
                    + 0.33 * drop(t - 0.158, hz: 1318, decay: 17, glide: 0.08)
            case .navigate:
                sample = drop(t, hz: 659, decay: 57, glide: 2.1)
                    + 0.22 * drop(t - 0.008, hz: 988, decay: 66, glide: 0.3)
            case .favorite, .unfavorite:
                let rising = cue == .favorite
                sample = 0.85 * drop(t, hz: rising ? 659 : 988, decay: 47, glide: 0.55)
                    + 0.72 * drop(t - 0.061, hz: rising ? 988 : 659, decay: 32, glide: 0.32)
            }
            let release = min(1, Double(frames - frame - 1) / 120)
            write(Int16(4200 * sample * release))
        }
        return wave
    }
}

// Return real SwiftUI buttons so roles, accessibility, menus and custom styles
// work as before. Only a completed action produces feedback.
func appButton<Content: View>(sound: ButtonSound.Cue = .tap, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void,
                              @ViewBuilder label: () -> Content) -> Button<Content> {
    Button(role: role, action: {
        ButtonSound.play(sound)
        action()
    }, label: label)
}

func appButton(_ title: LocalizedStringKey, role: ButtonRole? = nil,
               action: @escaping @MainActor () -> Void) -> Button<Text> {
    appButton(role: role, action: action) { Text(title) }
}

func appButton(_ title: LocalizedStringKey, systemImage: String, sound: ButtonSound.Cue = .tap, role: ButtonRole? = nil,
               action: @escaping @MainActor () -> Void) -> Button<Label<Text, Image>> {
    appButton(sound: sound, role: role, action: action) { Label(title, systemImage: systemImage) }
}

func appButton(verbatim title: String, action: @escaping @MainActor () -> Void) -> Button<Text> {
    appButton(action: action) { Text(verbatim: title) }
}

func appButton(verbatim title: String, systemImage: String,
               action: @escaping @MainActor () -> Void) -> Button<Label<Text, Image>> {
    appButton(action: action) { Label(title, systemImage: systemImage) }
}

// Native menus and links own their actions. Observe taps without replacing
// their navigation, presentation, or scrolling gestures.
struct NativeControlSound: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.simultaneousGesture(TapGesture().onEnded {
            if isEnabled { ButtonSound.play() }
        })
    }
}

extension Binding where Value: Equatable {
    var withSelectionSound: Binding<Value> {
        Binding(get: { wrappedValue }, set: { value, transaction in
            if value != wrappedValue { ButtonSound.play() }
            self.transaction(transaction).wrappedValue = value
        })
    }
}
