import SwiftUI
import UniformTypeIdentifiers

struct BackgroundMusicMenu: View {
    @ObservedObject var music: BackgroundMusicStore = .shared
    let controlColor: Color
    @State private var showingImporter = false

    var body: some View {
        LabeledContent {
            Menu {
                selectionButton("Default", selection: .defaultMusic)
                selectionButton("None", selection: .none)
                Button {
                    LiveContainerFilePickerCompatibility.prepare()
                    showingImporter = true
                } label: {
                    Label("Import MP3", systemImage: "square.and.arrow.down")
                }
                .disabled(music.isImporting)
                if !music.tracks.isEmpty {
                    Section {
                        ForEach(music.tracks) { track in
                            Button {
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
            } label: {
                HStack(spacing: 5) {
                    if music.isImporting { ProgressView() }
                    Text(verbatim: music.selectedTitle)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 180, alignment: .trailing)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(controlColor)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: music.selectedTitle))
            }
            .accessibilityIdentifier("settings.music")
        } label: {
            Label("Sound", systemImage: "speaker.wave.2.fill")
        }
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
            Button("OK") { music.errorMessage = nil }
        } message: { Text(music.errorMessage ?? "") }
    }

    private func selectionButton(_ title: LocalizedStringKey, selection: BackgroundMusicSelection) -> some View {
        Button {
            music.select(selection)
        } label: {
            if music.selection == selection { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }
}
