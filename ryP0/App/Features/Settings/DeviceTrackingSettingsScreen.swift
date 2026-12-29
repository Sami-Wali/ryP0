import SwiftUI

// MARK: - Device Tracking Settings Screen

struct DeviceTrackingSettingsScreen: View {

    // MARK: - Dependencies and State

    @ObservedObject var store: InstalledAppsStore
    @EnvironmentObject private var catalog: CatalogStore

    // MARK: - View

    var body: some View {
        Form {
            Section {
                LabeledContent("Tracking", value: store.deviceTrackingStatus)
                    .accessibilityIdentifier("device.tracking.status")
                Text(store.deviceTrackingExplanation)
                    .font(.footnote).foregroundStyle(.secondary)
                Text(TrollStoreCompatibility.requirement)
                    .font(.footnote).foregroundStyle(.secondary)
            } header: { Text("TrollStore") }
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
                .disabled(store.isChecking || !store.canAutomaticallyScanDevice)
                if let checked = store.lastCheckedAt {
                    LabeledContent("Last Checked", value: checked.formatted(date: .abbreviated, time: .shortened))
                }
                if let error = store.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Returning to ryP0 automatically rescans accessible TrollStore apps and checks their installed versions against your sources.")
            }
            .modifier(AppThemedRows())
        }
        .modifier(AppClassicFormLayout())
        .modifier(AppThemedScreen())
        .navigationTitle("Device App Tracking")
        .navigationBarTitleDisplayMode(.inline)
    }
}
