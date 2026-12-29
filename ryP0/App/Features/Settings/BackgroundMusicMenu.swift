import SwiftUI
import UniformTypeIdentifiers

struct BackgroundMusicMenu: View {
    @ObservedObject var music: BackgroundMusicStore = .shared
    let controlColor: Color
    @AppStorage(ButtonSound.preferenceKey) private var buttonSounds = true
    @AppStorage(ButtonSound.styleKey) private var buttonStyle = ButtonSound.Style.ryp0.rawValue
    @State private var showingImporter = false

    var body: some View {
        Menu { menuItems } label: {
            HStack(spacing: 10) {
                Label("Sound", systemImage: "speaker.wave.2.fill")
                    .font(.headline).foregroundStyle(.primary, controlColor)
                Spacer()
                if music.isImporting { ProgressView() }
                Text(verbatim: music.selectedTitle)
                    .foregroundStyle(controlColor)
                    .lineLimit(1).truncationMode(.middle)
                SettingsMenuIndicator()
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .modifier(NativeControlSound())
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Sound"))
        .accessibilityValue(Text(verbatim: music.selectedTitle))
        .accessibilityIdentifier("settings.music")
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.mp3]) { result in
            switch result {
            case .success(let url): Task { await music.importMP3(from: url) }
            case .failure(let error):
                let cocoa = error as NSError
                if cocoa.domain != NSCocoaErrorDomain || cocoa.code != CocoaError.userCancelled.rawValue {
                    music.errorMessage = error.localizedDescription
                }
            }
        }
        .alert("Sound", isPresented: Binding(
            get: { music.errorMessage != nil },
            set: { if !$0 { music.errorMessage = nil } }
        )) {
            appButton("OK") { music.errorMessage = nil }
        } message: { Text(music.errorMessage ?? "") }
    }

    @ViewBuilder private var menuItems: some View {
        selectionButton("Default", selection: .defaultMusic)
        selectionButton("None", selection: .none)
        appButton {
            LiveContainerFilePickerCompatibility.prepare()
            showingImporter = true
        } label: {
            Label("Import MP3", systemImage: "square.and.arrow.down")
        }
        .disabled(music.isImporting)
        if !music.tracks.isEmpty {
            Section {
                ForEach(music.tracks) { track in
                    appButton {
                        music.select(.imported(track.id))
                    } label: {
                        if music.selection == .imported(track.id) {
                            Label(track.title, systemImage: "checkmark")
                        } else {
                            Text(verbatim: track.title)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }
            }
        }
        Divider()
        Toggle(isOn: Binding(
            get: { buttonSounds },
            set: { enabled in
                buttonSounds = enabled
                if enabled { ButtonSound.play() }
            }
        )) {
            Label("Button Sounds", systemImage: "hand.tap")
        }
        .accessibilityIdentifier("settings.buttonSounds")
        Menu {
            Picker("Button Sound Style", selection: Binding(
                get: { buttonStyle },
                set: { value in
                    buttonStyle = value
                    ButtonSound.play()
                }
            )) {
                ForEach(ButtonSound.Style.allCases, id: \.self) { style in
                    Text(verbatim: style.rawValue).tag(style.rawValue)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Label("Button Sound Style", systemImage: "waveform")
        }
        .accessibilityIdentifier("settings.buttonSoundStyle")
    }

    private func selectionButton(_ title: LocalizedStringKey, selection: BackgroundMusicSelection) -> some View {
        appButton {
            music.select(selection)
        } label: {
            if music.selection == selection { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }
}
