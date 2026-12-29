import SwiftUI
import UniformTypeIdentifiers

// MARK: - Container Settings Screen

struct ContainerSettingsScreen: View {

    // MARK: - Dependencies and State

    @ObservedObject var store: InstalledAppsStore = .shared
    @EnvironmentObject private var catalog: CatalogStore
    @State private var showingFolderPicker = false
    @State private var hasSigningMismatch = false

    // MARK: - View

    var body: some View {
        Group {
            if store.isDeviceTracking { DeviceTrackingSettingsScreen(store: store) }
            else { containerSettings }
        }
    }

    // MARK: - Supporting Views and Actions

    private var containerSettings: some View {
        Form {
            Section {
                if let name = store.linkedFolderName {
                    LabeledContent("Linked Folder", value: name)
                    appButton("Change Folder", action: openFolderPicker)
                    appButton("Disconnect Folder", role: .destructive) {
                        store.disconnectFolder()
                        Task { await store.refresh(sources: catalog.sources, force: false) }
                    }
                } else if store.usingHostedFolders {
                    LabeledContent("Current Host", value: currentHostName)
                    Text("Apps in this \(store.container.title) and its shared folder are available automatically.")
                        .font(.footnote).foregroundStyle(.secondary)
                    appButton("Link a Different Folder", action: openFolderPicker)
                } else {
                    Text("Choose \(store.container.title)’s folder once to check its installed apps automatically on later visits.")
                        .foregroundStyle(.secondary)
                    appButton("Link \(store.container.title) Folder", action: openFolderPicker)
                }
                if hasSigningMismatch {
                    Label("The signing App ID differs from this app’s Bundle ID. If Files won’t open the folder, re-sign ryP0 with a matching provisioning profile.",
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                }
            } header: {
                Text("Connection")
            } footer: {
                Text("Choose \(store.container.title)’s folder or its Applications folder in Files. This connection is saved separately from other containers.")
            }
            .modifier(AppThemedRows())

            Section {
                appButton {
                    Task { await store.refresh(sources: catalog.sources) }
                } label: {
                    HStack {
                        Label("Check Installed Apps", systemImage: "arrow.clockwise")
                        Spacer()
                        if store.isChecking { ProgressView() }
                    }
                }
                .disabled(store.isChecking || !store.canScan)
                if let date = store.lastCheckedAt {
                    LabeledContent("Last Checked", value: date.formatted(date: .abbreviated, time: .shortened))
                }
                if let error = store.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("If the folder picker does not open inside \(store.container.title), enable Fix File Picker in the container’s settings.")
            }
            .modifier(AppThemedRows())
        }
        .modifier(AppClassicFormLayout())
        .modifier(AppThemedScreen())
        .navigationTitle(store.container.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { hasSigningMismatch = LiveContainerFilePickerCompatibility.hasStandaloneSigningMismatch }
        .modifier(LiveContainerFolderPicker(isPresented: $showingFolderPicker, store: store))
    }

    private func openFolderPicker() {
        LiveContainerFilePickerCompatibility.prepare()
        showingFolderPicker = true
    }

    private var currentHostName: String {
        if store.container == .strata || store.container == .kagura { return store.container.title }
        return hostInstanceName
    }

    private var hostInstanceName: String {
        switch LiveContainerSession.current.hostScheme {
        case "livecontainer": "LiveContainer 1"
        case "livecontainer2": "LiveContainer 2"
        case "livecontainer3": "LiveContainer 3"
        case "liveprocess": "LiveProcess"
        case "zcontainer": "zContainer"
        default: store.container.title
        }
    }
}

// MARK: - Live Container Folder Picker

private struct LiveContainerFolderPicker: ViewModifier {

    // MARK: - Dependencies and State

    @Binding var isPresented: Bool
    @ObservedObject var store: InstalledAppsStore
    @EnvironmentObject private var catalog: CatalogStore
    @State private var pickerError: String?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    Task { await store.linkFolder(url, sources: catalog.sources) }
                case .failure(let error):
                    if (error as NSError).code != CocoaError.userCancelled.rawValue {
                        pickerError = error.localizedDescription
                    }
                }
            }
            .alert("\(store.container.title) Folder", isPresented: Binding(get: { pickerError != nil }, set: { if !$0 { pickerError = nil } })) {
                appButton("OK") { pickerError = nil }
            } message: { Text(pickerError ?? "") }
    }
}
