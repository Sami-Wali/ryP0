import SwiftUI
import UniformTypeIdentifiers

// MARK: - Installation Locations Screen

struct InstallationLocationsScreen: View {

    // MARK: - Dependencies and State

    @ObservedObject private var containers: InstalledAppContainersStore
    @ObservedObject private var availability = InstallerAvailability.shared

    // MARK: - Initialization

    init(containers: InstalledAppContainersStore? = nil) {
        _containers = ObservedObject(wrappedValue: containers ?? .shared)
    }

    private func connectionStatus(_ store: InstalledAppsStore) -> String {
        if store.isDeviceTracking { return store.deviceTrackingStatus }
        if store.usingHostedFolders { return String(localized: "Connected automatically") }
        if let name = store.linkedFolderName { return String(localized: "Linked folder: \(name)") }
        if store.canScan { return String(localized: "Reconnect folder") }
        return availability.contains(store.container.installer) ? String(localized: "Detected · Choose folder") : String(localized: "Choose folder to connect")
    }

    // MARK: - View

    var body: some View {
        Form {
            Section {
                ForEach(InstalledAppContainer.allCases) { container in
                    let store = containers.store(for: container)
                    NavigationLink {
                        ContainerSettingsScreen(store: store)
                    } label: {
                        HStack(spacing: 12) {
                            InstallerIcon(installer: container.installer).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(container.title)
                                Text(connectionStatus(store))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if store.updateCount > 0 {
                                Text("\(store.updateCount)").font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .modifier(NativeControlSound())
                }
            } footer: {
                Text("Each installation location has its own app list. Automatic device tracking requires the TrollStore edition of ryP0 installed through TrollStore. For another container, choose its folder once in Files.")
            }
            .modifier(AppThemedRows())
        }
        .modifier(AppClassicFormLayout())
        .modifier(AppThemedScreen())
        .navigationTitle("Installation Locations")
        .navigationBarTitleDisplayMode(.inline)
    }
}
