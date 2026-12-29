import SwiftUI
import UniformTypeIdentifiers

// MARK: - Sources Screen

struct SourcesScreen: View {

    // MARK: - Dependencies and State

    @EnvironmentObject private var catalog: CatalogStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    var asSheet = false

    @State private var urlsText = ""
    @State private var isSaving = false
    @State private var completedSources = 0
    @State private var totalSources = 0
    @State private var failures: [String] = []
    @State private var editingSource: RepositorySource?
    @State private var deletingSource: RepositorySource?
    @State private var showingSourceSelection = false
    @State private var showingImporter = false
    @State private var showingExporter = false
    @State private var exportDocument: SourcesFileDocument?
    @State private var isExporting = false
    @State private var transferMessage: String?
    @State private var transferError: String?

    private var isBusy: Bool { isSaving || isExporting }
    private var selectedAccent: Color { visualTheme.accent(AppAccent(rawValue: accent) ?? .blue).color }
    private var transferLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
    }

    // MARK: - View

    var body: some View {
        AppNavigationStack {
            List {
                Group {
                Section {
                    Text("One secure repository JSON URL per line. Sources are saved only on this device.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $urlsText)
                        .frame(minHeight: 110)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .accessibilityLabel("Source URLs, one per line")
                        .disabled(isBusy)
                    appButton {
                        if let value = UIPasteboard.general.string { urlsText = value }
                    } label: {
                        Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
                    }
                    .disabled(isBusy)
                    appButton {
                        completedSources = 0
                        totalSources = urlsText.split(whereSeparator: \.isNewline)
                            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
                        isSaving = true
                        transferMessage = nil
                        Task {
                            failures = await catalog.addSources(from: urlsText) { completed, total in
                                completedSources = completed
                                totalSources = total
                            }
                            if failures.isEmpty { urlsText = "" }
                            isSaving = false
                        }
                    } label: {
                        if isSaving { ProgressView() } else { Label("Save Sources", systemImage: "plus") }
                    }
                    .disabled(isBusy || urlsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if isSaving {
                        ProgressView(value: Double(completedSources), total: Double(max(totalSources, 1)))
                        Text("\(completedSources) / \(totalSources) links checked")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Add Sources")
                }

                Section {
                    transferLayout {
                        appButton { exportSources() } label: {
                            Label("Export", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .modifier(AppGlassActionSurface(foreground: selectedAccent,
                                    fallbackFill: AnyShapeStyle(Color.primary.opacity(0.055)),
                                    fallbackForeground: selectedAccent, shape: Capsule()))
                        }
                        .accessibilityIdentifier("sources.export")
                        appButton {
                            LiveContainerFilePickerCompatibility.prepare()
                            showingImporter = true
                        } label: {
                            Label("Import", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .modifier(AppGlassActionSurface(foreground: selectedAccent,
                                    fallbackFill: AnyShapeStyle(Color.primary.opacity(0.055)),
                                    fallbackForeground: selectedAccent, shape: Capsule()))
                        }
                        .accessibilityIdentifier("sources.import")
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                    if isExporting { ProgressView("Preparing export…") }
                    if let transferMessage {
                        Text(transferMessage).font(.footnote).foregroundStyle(.secondary)
                    }
                }

                if !failures.isEmpty {
                    Section("Could Not Import") {
                        ForEach(failures, id: \.self) { failure in
                            Text(failure).foregroundStyle(.red)
                        }
                    }
                }

                Section("Saved Sources") {
                    if catalog.sources.count > 1 {
                        appButton("Choose Multiple Sources", systemImage: "checklist") { showingSourceSelection = true }
                    }
                    ForEach(catalog.sources) { source in
                        let isSelected = catalog.selectedSourceIDs.contains(source.id)
                        HStack(spacing: 12) {
                            appButton {
                                catalog.selectSource(source)
                                if asSheet { dismiss() }
                            } label: {
                                SourceRowLabel(source: source, isSelected: isSelected)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            Menu {
                                appButton("Edit", systemImage: "pencil") { editingSource = source }
                                if !source.isLocal {
                                    appButton("Copy Source URL", systemImage: "doc.on.doc") {
                                        UIPasteboard.general.string = source.url
                                    }
                                }
                                if catalog.sources.count > 1 {
                                    appButton("Delete", systemImage: "trash", role: .destructive) {
                                        deletingSource = source
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.title3)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .modifier(NativeControlSound())
                            .accessibilityLabel("Options for \(source.name)")
                            .disabled(isBusy)
                        }
                    }
                }
            }
                .modifier(AppThemedRows())
            }
            .modifier(AppClassicFormLayout())
            .modifier(AppThemedScreen())
            .navigationTitle("Manage Sources")
            .toolbar {
                if asSheet {
                    ToolbarItem(placement: .topBarLeading) {
                        appButton { dismiss() } label: { Image(systemName: "xmark").modifier(AppToolbarLabel()) }
                            .accessibilityLabel("Close")
                    }
                    .appToolbarBackground(visualTheme)
                }
            }
            .sheet(isPresented: $showingSourceSelection) {
                SourceSelectionScreen(selectedIDs: Set(catalog.selectedSourceIDs))
            }
            .sheet(item: $editingSource) { source in
                EditSourceSheet(source: source)
                    .environmentObject(catalog)
            }
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json, .plainText, .data]) { result in
                switch result {
                case .success(let file): importSources(file)
                case .failure(let error): showTransferError(error)
                }
            }
            .fileExporter(isPresented: $showingExporter, document: exportDocument, contentType: .json,
                          defaultFilename: "ryP0-Sources") { result in
                if case .failure(let error) = result { showTransferError(error) }
            }
            .alert("Sources", isPresented: Binding(get: { transferError != nil }, set: { if !$0 { transferError = nil } })) {
                appButton("OK") { transferError = nil }
            } message: { Text(transferError ?? "") }
            .confirmationDialog("Delete \(deletingSource?.name ?? String(localized: "source"))?", isPresented: Binding(
                get: { deletingSource != nil },
                set: { if !$0 { deletingSource = nil } }
            )) {
                appButton("Delete Source", role: .destructive) {
                    if let deletingSource {
                        Task {
                            do { try await catalog.deleteSource(deletingSource) }
                            catch { showTransferError(error) }
                        }
                    }
                    deletingSource = nil
                }
            } message: {
                Text("This removes the source from this device. It does not change the remote repository.")
            }
        }
    }

    // MARK: - Supporting Views and Actions

    private func importSources(_ file: URL) {
        isSaving = true
        failures = []
        transferMessage = nil
        completedSources = 0
        totalSources = 0
        Task {
            defer { isSaving = false }
            do {
                let report = try await catalog.importSources(from: file) { completed, total in
                    completedSources = completed
                    totalSources = total
                }
                failures = report.failures
                transferMessage = report.summary
            } catch { showTransferError(error) }
        }
    }

    // MARK: - Source Export

    private func exportSources() {
        isExporting = true
        Task {
            defer { isExporting = false }
            do {
                exportDocument = SourcesFileDocument(data: try await catalog.exportSources())
                LiveContainerFilePickerCompatibility.prepare()
                showingExporter = true
            } catch { showTransferError(error) }
        }
    }

    private func showTransferError(_ error: Error) {
        guard (error as? CocoaError)?.code != .userCancelled else { return }
        transferError = error.localizedDescription
    }
}

// MARK: - Source Selection

struct SourceSelectionScreen: View {
    @EnvironmentObject private var catalog: CatalogStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedIDs: Set<String>

    init(selectedIDs: Set<String>) {
        _selectedIDs = State(initialValue: selectedIDs)
    }

    var body: some View {
        AppNavigationStack {
            List {
                Section {
                    ForEach(catalog.sources) { source in
                        let isSelected = selectedIDs.contains(source.id)
                        appButton {
                            if isSelected { selectedIDs.remove(source.id) }
                            else { selectedIDs.insert(source.id) }
                        } label: {
                            SourceRowLabel(source: source, isSelected: isSelected, showsUnselectedIcon: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                } footer: {
                    Text("Select the sources you want to browse together. Keep at least one selected.")
                }
                .modifier(AppThemedRows())
            }
            .modifier(AppClassicFormLayout())
            .modifier(AppThemedScreen())
            .navigationTitle("Choose Multiple Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    appButton("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    appButton("Done") {
                        catalog.setVisibleSources(selectedIDs)
                        dismiss()
                    }
                    .disabled(!catalog.sources.contains { selectedIDs.contains($0.id) })
                }
            }
        }
    }
}

private struct SourceRowLabel: View {
    let source: RepositorySource
    let isSelected: Bool
    var showsUnselectedIcon = false

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(url: source.iconURL, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(source.name).font(.headline).foregroundStyle(.primary)
                Text(source.isLocal ? String(localized: "Imported file") : (URL(string: source.url)?.host ?? source.url))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            } else if showsUnselectedIcon {
                Image(systemName: "circle")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Sources File Document

struct SourcesFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    // MARK: - Properties

    let data: Data

    // MARK: - Initialization

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw SourceFileError.invalidFile }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

// MARK: - Edit Source Sheet

private struct EditSourceSheet: View {

    // MARK: - Dependencies and State

    @EnvironmentObject private var catalog: CatalogStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appVisualTheme) private var visualTheme
    let source: RepositorySource
    @State private var name = ""
    @State private var urlText = ""
    @State private var error: String?
    @State private var saving = false

    // MARK: - View

    var body: some View {
        AppNavigationStack {
            Form {
                Group {
                TextField("Name", text: $name)
                if source.isLocal {
                    Label("Imported file", systemImage: "doc")
                        .foregroundStyle(.secondary)
                } else {
                    TextField("JSON URL", text: $urlText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                if let error { Text(error).foregroundStyle(.red) }
                }
                .modifier(AppThemedRows())
            }
            .modifier(AppClassicFormLayout())
            .modifier(AppThemedScreen())
            .navigationTitle("Edit Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    appButton { dismiss() } label: { Text("Cancel").modifier(AppToolbarLabel()) }
                }
                .appToolbarBackground(visualTheme)
                ToolbarItem(placement: .confirmationAction) {
                    appButton {
                        saving = true
                        Task {
                            do {
                                try await catalog.editSource(source, name: name, urlText: urlText)
                                dismiss()
                            } catch {
                                self.error = error.localizedDescription
                            }
                            saving = false
                        }
                    } label: { Text("Save").modifier(AppToolbarLabel()) }
                    .disabled(saving)
                }
                .appToolbarBackground(visualTheme)
            }
            .onAppear { name = source.name; urlText = source.url }
        }
    }
}
