import SwiftUI

// MARK: - Downloads Screen

@MainActor
struct DownloadsScreen: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.appCompactTabHeader) private var compactTabHeader
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var savedActionIconSize: CGFloat = 16
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue
    @ObservedObject private var downloads = DownloadStore.shared
    @State private var export: PackageFileExport?
    @State private var fileShare: DownloadedPackageShare?
    @State private var message: String?
    @State private var deletingID: UUID?
    @State private var showingHelp = false
    @State private var storageErrorHeight: CGFloat = 0
    private let openApps: () -> Void
    private var selectedAccent: AppAccent { visualTheme.accent(AppAccent(rawValue: accent) ?? .blue) }

    // MARK: - Initialization

    init(downloads: DownloadStore? = nil, openApps: @escaping () -> Void = {}) {
        self.downloads = downloads ?? .shared
        self.openApps = openApps
    }

    // MARK: - View

    var body: some View {
        AppNavigationStack {
            Group {
                if downloads.records.isEmpty {
                    GeometryReader { geometry in
                        emptyList(availableHeight: geometry.size.height)
                    }
                } else {
                    List {
                        if let error = downloads.storageError {
                            Section { Text(error).foregroundStyle(.red) }
                        }
                        ForEach(downloads.records) { record in
                            downloadRow(record)
                                .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))
                                .listRowBackground(AppCardSurface(cornerRadius: 20))
                                .listRowSeparator(.hidden)
                                .disabled(deletingID == record.id)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    appButton(role: .destructive) { deleteDownload(record) } label: {
                                        Label("Delete File", systemImage: "trash.fill")
                                    }
                                    .disabled(savedFileActionIsBusy)
                                }
                        }
                    }
                    .listStyle(.plain)
                    .contentMargins(.horizontal, visualTheme == .ios3 ? 16 : 20, for: .scrollContent)
                    .contentMargins(.top, 12, for: .scrollContent)
                    .listRowSpacing(12)
                    .scrollContentBackground(.hidden)
                    .background {
                        if !visualTheme.usesCustomCanvas { AppCanvasBackground() }
                    }
                }
            }
            .modifier(AppThemedScreen())
            .navigationTitle("Downloads")
            .navigationBarTitleDisplayMode(compactTabHeader || visualTheme == .ios3 ? .inline : .automatic)
            .background {
                if !visualTheme.usesCustomCanvas {
                    AppCanvasBackground().ignoresSafeArea()
                }
            }
            .toolbarBackground(visualTheme == .ios3 ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    appButton { showingHelp = true } label: {
                        Image(systemName: "info.circle").modifier(AppToolbarLabel())
                    }
                    .accessibilityLabel("About Downloads")
                }
                .appToolbarBackground(visualTheme)
            }
            .sheet(isPresented: $showingHelp) { downloadHelp }
            .sheet(item: $export) { saved in
                PackageFileExportSheet(url: saved.url) { export = nil }
            }
            .sheet(item: $fileShare) { share in
                DownloadedPackageShareSheet(share: share) { error in
                    fileShare = nil
                    if let error { message = error.localizedDescription }
                }
            }
            .alert("Downloads", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                appButton("OK") { message = nil }
            } message: { Text(message ?? "") }
        }
    }

    // MARK: - Empty Downloads

    private func emptyList(availableHeight: CGFloat) -> some View {
        List {
            if let error = downloads.storageError {
                Section {
                    Text(error).foregroundStyle(.red)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { storageErrorHeight = $0 }
                }
            }
            Section {
                // Include the error row's standard vertical insets and
                // section spacing when reserving room above the card.
                let errorHeight = downloads.storageError == nil ? 0
                    : storageErrorHeight + 22 + (visualTheme == .ios3 ? 8 : 14)
                LibraryEmptyStateCard(minimumHeight: availableHeight - errorHeight - 24,
                                      liftsAboveCenter: false) {
                    emptyState
                }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 12, for: .scrollContent)
        .contentMargins(.bottom, 12, for: .scrollContent)
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .listSectionSpacing(visualTheme == .ios3 ? 8 : 14)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Downloads Yet", systemImage: "arrow.down.circle")
        } description: {
            Text("Download an app from the Apps page to see it here.")
        } actions: {
            appButton("Apps Page", action: openApps)
                .modifier(AppGlassProminentButton())
                .buttonBorderShape(.capsule)
                .accessibilityHint("Opens the Apps tab")
        }
    }

    // MARK: - Saved File Actions

    private func deleteDownload(_ record: DownloadRecord) {
        guard !savedFileActionIsBusy else { return }
        deletingID = record.id
        Task {
            defer { deletingID = nil }
            do { try await downloads.delete(record.id) }
            catch { message = error.localizedDescription }
        }
    }

    // MARK: - Download Rows

    func downloadRow(_ record: DownloadRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if visualTheme == .ios3 && dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        AppIconView(url: record.iconURL, size: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                            Text([record.displayVersion, record.channel.map { VersionChannel($0).title } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    phaseBadge(record.phase)
                }
            } else {
            HStack(spacing: 12) {
                AppIconView(url: record.iconURL, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.name).font(.headline).lineLimit(1)
                    Text([record.displayVersion, record.channel.map { VersionChannel($0).title } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                phaseBadge(record.phase)
            }
            }
            if record.phase == .downloading || record.phase == .paused {
                VStack(alignment: .leading, spacing: 6) {
                    if record.expected > 0 {
                        ProgressView(value: min(1, Double(record.received) / Double(record.expected)))
                        Text("\(bytes(record.received)) / \(bytes(record.expected))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        HStack {
                            if record.phase != .paused { ProgressView() }
                            Text(bytes(record.received)).font(.caption.monospacedDigit())
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            if record.phase.isActive {
                Text("Keep ryP0 open while downloading. Downloads pause when you leave and resume when you return.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = record.error { Text(error).font(.caption).foregroundStyle(.red).padding(.vertical, 6) }
            if record.phase.isActive {
                appButton(role: .cancel) { downloads.cancel(record.id) } label: {
                    transferActionLabel("Cancel")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel \(record.name) download")
                .accessibilityIdentifier("downloads.cancel.\(record.id)")
            } else if downloads.file(for: record) != nil {
                DownloadActionsLayout {
                    appButton { shareSavedIPA(record) } label: {
                        savedActionLabel("Share", systemImage: "square.and.arrow.up", iconWeight: .bold)
                            .modifier(AppGlassActionSurface(
                                foreground: selectedAccent.color,
                                fallbackFill: AnyShapeStyle(Color.primary.opacity(0.055)),
                                fallbackForeground: selectedAccent.color,
                                shape: Capsule()
                            ))
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(Text("Share \(record.name) \(record.packageType)"))
                    .disabled(savedFileActionIsBusy)
                    appButton {
                        saveIPA(record)
                    } label: {
                        savedActionLabel("Save", systemImage: "folder")
                            .modifier(AppGlassActionSurface(
                                tint: selectedAccent.color.opacity(0.35),
                                fallbackFill: AnyShapeStyle(selectedAccent.color),
                                fallbackForeground: selectedAccent.foreground,
                                shape: Capsule()
                            ))
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(Text("Save \(record.name) \(record.packageType) to Files"))
                    .accessibilityHint("Choose a folder in Files to save a copy")
                    .accessibilityIdentifier("downloads.saveIPA.\(record.id)")
                    .disabled(savedFileActionIsBusy)
                }
                .font(.subheadline)

            } else {
                if record.phase == .completed { Text("The saved file is missing.").font(.caption).foregroundStyle(.secondary) }
                appButton { downloads.retry(record.id) } label: {
                    transferActionLabel("Retry", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Retry \(record.name) download")
                .accessibilityIdentifier("downloads.retry.\(record.id)")
            }
        }
    }

    private var savedFileActionIsBusy: Bool {
        deletingID != nil || fileShare != nil || export != nil
    }

    private func savedActionLabel(_ title: LocalizedStringKey, systemImage: String,
                                  iconWeight: Font.Weight = .semibold) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .resizable()
                .scaledToFit()
                .frame(width: savedActionIconSize, height: savedActionIconSize)
                .fontWeight(iconWeight)
                .accessibilityHidden(true)
            Text(title).lineLimit(1)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    private func transferActionLabel(_ title: LocalizedStringKey, systemImage: String? = nil) -> some View {
        Group {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 20)
        .frame(minHeight: 44)
        .modifier(AppGlassActionSurface(
            foreground: selectedAccent.color,
            fallbackFill: AnyShapeStyle(Color.primary.opacity(0.055)),
            fallbackForeground: selectedAccent.color,
            shape: Capsule()
        ))
    }

    private func phaseBadge(_ phase: DownloadPhase) -> some View {
        let color: Color = switch phase {
        case .completed: .green
        case .failed: .red
        case .cancelled: .secondary
        case .downloading, .queued, .paused: selectedAccent.color
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                Image(systemName: phaseSymbol(phase)).foregroundStyle(color)
                Text(phase.title).foregroundStyle(.secondary)
            }
            .fixedSize()
            Image(systemName: phaseSymbol(phase)).foregroundStyle(color)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(color.opacity(0.08), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(phase.title)
    }

    private var downloadHelp: some View {
        AppNavigationStack {
            List {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Saved on this device").font(.headline)
                            Text("Completed IPA and TIPA files stay here. Use Share to send the file or Save to keep a copy in Files.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "internaldrive").foregroundStyle(selectedAccent.color) }
                    Label {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Save to Files").font(.headline)
                            Text("Tap Save, choose a folder in Files, then confirm to save a copy of the downloaded IPA or TIPA. No download link or installer is opened. The original file stays in ryP0.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "folder").foregroundStyle(selectedAccent.color) }
                    Label {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("TrollStore packages").font(.headline)
                            Text("TIPA files are application packages accepted by TrollStore. Use Share to send the saved file to TrollStore. Standard TrollStore works with ryP0 on iOS 17.0 only. Sharing or opening an install link does not confirm installation.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: {
                        InstallerIcon(installer: .trollStore).foregroundStyle(selectedAccent.color)
                    }
                    Label {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Swipe left to delete").font(.headline)
                            Text("Deleting permanently removes the saved package from ryP0, not installed apps or copies exported to Files.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "trash").foregroundStyle(selectedAccent.color) }
                }
                .padding(.vertical, 4)
                .modifier(AppThemedRows())
            }
            .modifier(AppThemedScreen())
            .navigationTitle("About Downloads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if visualTheme == .ios3 {
                        appButton { showingHelp = false } label: { Text("Done").modifier(AppToolbarLabel()) }
                            .buttonStyle(.plain)
                    } else {
                        appButton("Done") { showingHelp = false }
                    }
                }
                .appToolbarBackground(visualTheme)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func saveIPA(_ record: DownloadRecord) {
        guard !savedFileActionIsBusy else { return }
        do { export = try PackageFileExport.savedDownload(record.id, from: downloads) }
        catch { message = error.localizedDescription }
    }

    private func shareSavedIPA(_ record: DownloadRecord) {
        guard !savedFileActionIsBusy else { return }
        do { fileShare = try DownloadedPackageShare(recordID: record.id, downloads: downloads) }
        catch { message = error.localizedDescription }
    }
    private func phaseSymbol(_ phase: DownloadPhase) -> String {
        switch phase {
        case .completed: "checkmark.circle.fill"
        case .downloading: "arrow.down.circle"
        case .paused: "pause.circle.fill"
        case .queued: "clock"
        case .failed: "exclamationmark.circle.fill"
        case .cancelled: "xmark.circle"
        }
    }
    private func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: count, countStyle: .file) }
}

// MARK: - Download Actions Layout

private struct DownloadActionsLayout<Content: View>: View {

    // MARK: - Dependencies and State

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ViewBuilder var content: () -> Content

    // MARK: - View

    var body: some View {
        DownloadActionButtonsLayout(forceStack: dynamicTypeSize.isAccessibilitySize) {
            content()
        }
    }
}

// MARK: - Download Action Buttons Layout

/// Measure translated actions before choosing a horizontal row or vertical stack.
private struct DownloadActionButtonsLayout: Layout {

    // MARK: - Properties

    let forceStack: Bool
    private let spacing: CGFloat = 10

    private func metrics(width: CGFloat?, subviews: Subviews) -> (width: CGFloat, stack: Bool, sizes: [CGSize]) {
        let gaps = spacing * CGFloat(max(0, subviews.count - 1))
        let idealWidth = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let rowWidth = idealWidth * CGFloat(subviews.count) + gaps
        let available = max(0, width ?? rowWidth)
        let stack = forceStack || rowWidth > available + 0.5
        let childWidth = stack ? available : max(0, (available - gaps) / CGFloat(max(1, subviews.count)))
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: childWidth, height: nil)) }
        return (available, stack, sizes)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let values = metrics(width: proposal.width, subviews: subviews)
        let height = values.stack
            ? values.sizes.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, subviews.count - 1))
            : values.sizes.map(\.height).max() ?? 0
        return CGSize(width: values.width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let values = metrics(width: bounds.width, subviews: subviews)
        let childWidth = values.stack ? bounds.width
            : max(0, (bounds.width - spacing * CGFloat(max(0, subviews.count - 1))) / CGFloat(max(1, subviews.count)))
        var y = bounds.minY
        for (index, subview) in subviews.enumerated() {
            let offset = CGFloat(index) * (childWidth + spacing)
            // SwiftUI mirrors custom layout coordinates for right-to-left languages.
            let x = bounds.minX + (values.stack ? 0 : offset)
            subview.place(at: CGPoint(x: x, y: y), anchor: UnitPoint(x: 0, y: 0),
                          proposal: ProposedViewSize(width: childWidth, height: values.sizes[index].height))
            if values.stack { y += values.sizes[index].height + spacing }
        }
    }
}
