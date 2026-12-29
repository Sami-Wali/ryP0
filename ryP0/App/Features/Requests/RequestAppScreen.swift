import SwiftUI

// MARK: - Request App Screen

struct RequestAppScreen: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.appCompactTabHeader) private var compactTabHeader
    @Environment(\.appTabIsActive) private var isTabActive
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("ryp0.native.accent") private var savedAccent = AppAccent.blue.rawValue
    @EnvironmentObject private var catalog: CatalogStore
    @StateObject private var requester = RequestUserSession.shared
    @State private var draft = AppRequestDraft()
    @State private var requestCategories = ["Tools", "Sideloading", "Games", "Social", "EMU", "Movies"]
    @State private var isSubmitting = false
    @State private var isExtracting = false
    @State private var extractionTask: Task<Void, Never>?
    @State private var extractionGeneration = 0
    @State private var alertMessage: String?
    @State private var retryUntil: Date?
    @State private var sourceSelection = SourceAppRequestSelection()
    @State private var batchCompleted = 0
    @State private var batchTotal = 0
    @State private var showingGuidelines = false
    @State private var formWidth: CGFloat = 0
    @FocusState private var focusedField: Field?

    // MARK: - Initialization

    init(draft: AppRequestDraft = AppRequestDraft(), sourceSelection: SourceAppRequestSelection = SourceAppRequestSelection()) {
        _draft = State(initialValue: draft)
        _sourceSelection = State(initialValue: sourceSelection)
    }

    /// Keeps the form and its button together in the middle of wide screens.
    private static let readableWidth: CGFloat = 600

    private enum Field { case source, name, description, search }

    private var isBusy: Bool { isSubmitting || isExtracting || requester.isSigningIn }
    private var accent: AppAccent { visualTheme.accent(AppAccent(rawValue: savedAccent) ?? .blue) }
    /// Space Gray looks disabled on controls, so it borrows the theme's own highlight.
    private var controlColor: Color {
        guard accent == .spaceGray else { return accent.color }
        return switch visualTheme {
        case .winter: WinterPalette.ice
        case .aurora: AuroraPalette.mint
        case .orbit: OrbitPalette.cyan
        case .ps3: PS3Palette(accent: accent).highlight
        case .standard, .ios3: .primary
        }
    }
    private var hasLink: Bool { !draft.sourceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isSourceRequest: Bool { draft.method == .repository }
    private var hasLoadedSource: Bool {
        isSourceRequest && validSource != nil && sourceSelection.sourceURL == validSource
            && !sourceSelection.candidates.isEmpty
    }
    private var needsAppSelection: Bool { isSourceRequest && !hasLoadedSource }
    private var canSubmit: Bool {
        if isSourceRequest {
            return hasLoadedSource && sourceSelection.canSubmit(allowedCategories: requestCategories)
        }
        return validSubmission != nil
    }
    private var validSource: String? {
        try? AppRequestSubmission.normalizedSource(draft.sourceURL, method: draft.method)
    }
    private var validSubmission: AppRequestSubmission? {
        guard requestCategories.contains(draft.category) else { return nil }
        return try? draft.submission.validated(requireSelectedApp: true)
    }

    // MARK: - View

    var body: some View {
        AppNavigationStack {
            Form {
                // The empty page only asks for a link; the rest follows from it.
                if !hasLink { heroSection }
                Group {
                    linkSection
                    if hasLink {
                        if isSourceRequest {
                            if hasLoadedSource { sourceAppsSection }
                        } else {
                            requestDetailsSection
                        }
                    }
                    accountSection
                }
                .modifier(AppThemedRows())
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: hasLink)
            .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: draft.method)
            .modifier(AppClassicFormLayout())
            .modifier(RequestReadableWidth(width: formWidth, maximum: Self.readableWidth))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { formWidth = $0 }
            .modifier(AppThemedScreen())
            .disabled(isBusy)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Request App")
            .navigationBarTitleDisplayMode(compactTabHeader || visualTheme == .ios3 ? .inline : .automatic)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { focusedField = nil; showingGuidelines = true } label: {
                        toolbarIcon("questionmark")
                    }
                    .accessibilityLabel("Request Guidelines")
                    .accessibilityIdentifier("request.guidelines")
                }
                .appToolbarBackground(visualTheme)
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        MyRequestsScreen()
                    } label: {
                        toolbarIcon("tray")
                    }
                    .accessibilityLabel("My Requests")
                    .accessibilityHint("View your submitted app requests and administrator replies")
                    .accessibilityIdentifier("request.myRequests")
                }
                .appToolbarBackground(visualTheme)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let waiting = hasLink && !needsAppSelection && (retryUntil.map { $0 > context.date } ?? false)
                    VStack(spacing: 8) {
                        if hasLink, let error = requester.error {
                            Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                        }
                        if waiting, let retryUntil {
                            Text("Try again in \(max(1, Int(ceil(retryUntil.timeIntervalSince(context.date))))) seconds")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        HStack {
                            if isExtracting {
                                if visualTheme == .ios3 {
                                    Button("Cancel") { cancelExtraction() }
                                        .buttonStyle(ClassicButtonStyle(prominent: false))
                                } else {
                                    Button("Cancel") { cancelExtraction() }
                                }
                            }
                            Button {
                                focusedField = nil
                                if !hasLink { pasteLink() }
                                else if !requester.canSubmit { Task { await requester.signIn() } }
                                else if needsAppSelection { beginExtraction() }
                                else { Task { await sendRequest() } }
                            } label: {
                                HStack {
                                    if isBusy { ProgressView() }
                                    else if !hasLink { Image(systemName: "doc.on.clipboard") }
                                    Text(submitTitle)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .modifier(RequestMainButton(color: controlColor))
                            .controlSize(.large)
                            .disabled(isBusy || (hasLink && !canPerformLinkAction(waiting: waiting)))
                            .accessibilityIdentifier("request.submit")
                        }
                    }
                    .frame(maxWidth: visualTheme == .ios3 ? .infinity : Self.readableWidth)
                    .padding(.horizontal, visualTheme == .ios3 ? 12 : 20)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .modifier(AppBottomActionSurface())
                    // Keep this container enabled so a disabled Send Request
                    // button still lets the user drag down to hide the keyboard.
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 12)
                            .onChanged { value in
                                if value.translation.height > 18,
                                   value.translation.height > abs(value.translation.width) {
                                    focusedField = nil
                                }
                            }
                    )
                    .accessibilityAction(named: "Hide Keyboard") { focusedField = nil }
                }
            }
            .task(id: isTabActive ? catalog.activeSourceID : nil) {
                if isTabActive { await refreshCategories() }
            }
            .task(id: isTabActive) {
                if isTabActive { await requester.refresh() }
            }
            .onChange(of: catalog.browseIndex?.orderedCategories) { _, _ in
                if isTabActive && catalog.activeSource.isManagedCatalog { Task { await refreshCategories() } }
            }
            .onDisappear { cancelExtraction(); requester.cancelSignIn() }
            .onChange(of: isTabActive) { _, active in
                if !active { focusedField = nil; cancelExtraction(); requester.cancelSignIn() }
            }
            .sheet(isPresented: $showingGuidelines) { RequestGuidelinesSheet() }
            .alert("App Request", isPresented: Binding(
                get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK") { alertMessage = nil }
            } message: { Text(alertMessage ?? "") }
        }
    }

    // MARK: - Supporting Views and Actions

    private func toolbarIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(visualTheme == .ios3 ? Color.white : Color.accentColor)
            .modifier(AppToolbarLabel())
            .frame(width: visualTheme == .ios3 ? 44 : 34,
                   height: visualTheme == .ios3 ? 44 : 34)
    }

    private var heroSection: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 36, weight: .bold))
                    .foregroundStyle(controlColor)
                    .frame(width: 84, height: 84)
                    .modifier(RequestSelectionSurface(color: controlColor, selected: true, interactive: false,
                                                      shape: RoundedRectangle(cornerRadius: 20, style: .continuous)))
                    .frame(height: 168)
                    .background { OnboardingRingsView(tintColor: controlColor).scaleEffect(0.75) }
                    .accessibilityHidden(true)
                Text("Which app is missing?")
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Paste its link to request it. An administrator reviews every request before publishing.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
        }
    }

    private var linkSection: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "link")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(controlColor)
                    .accessibilityHidden(true)
                TextField(hasLink ? sourcePrompt : String(localized: "App link"),
                          text: Binding(get: { draft.sourceURL }, set: changeSource))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.done)
                    .focused($focusedField, equals: .source)
                    .accessibilityIdentifier("request.source")
                SourceLinkButtons(text: Binding(get: { draft.sourceURL }, set: changeSource), usesGlass: true)
            }
            .modifier(SourceLinkRowLayout())
            if hasLink {
                methodPicker
                if hasLoadedSource {
                    Button("Reload Source") { beginExtraction() }
                        .disabled(validSource == nil)
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if !hasLink {
                    Text("Works with GitHub projects, app sources, IPA links, and Telegram channels.")
                } else if focusedField != .source, validSource == nil {
                    Text(sourceError).foregroundStyle(.red)
                }
                if !AppRequestClient.shared.isConfigured {
                    Label("App requests are currently unavailable in this build.", systemImage: "exclamationmark.triangle")
                }
            }
        }
    }

    /// The type follows the link; tapping another one corrects a wrong guess.
    private var methodPicker: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                 count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 8) {
            ForEach(AppRequestMethod.allCases) { method in
                let selected = method == draft.method
                Button { selectMethod(method) } label: {
                    VStack(spacing: 5) {
                        methodIcon(method).frame(width: 20, height: 20)
                        Text(verbatim: method.shortLabel)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .modifier(RequestSelectionSurface(color: controlColor, selected: selected,
                                                      shape: RoundedRectangle(cornerRadius: 12, style: .continuous)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(method.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("request.method.\(method.rawValue)")
            }
        }
        .modifier(RequestGlassGroup())
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Request from")
        .accessibilityIdentifier("request.method")
    }

    @ViewBuilder private func methodIcon(_ method: AppRequestMethod) -> some View {
        switch method {
        case .github: Image("github-symbol").renderingMode(.template).resizable().scaledToFit()
        case .repository: Image(systemName: "square.stack.3d.up.fill")
        case .directURL: Image(systemName: "shippingbox.fill")
        case .telegram: Image(systemName: "paperplane.fill")
        }
    }

    /// Signing in happens from the main button, so only a signed-in account needs a row.
    @ViewBuilder private var accountSection: some View {
        if let credential = requester.credential, credential.isValid {
            Section {
                HStack {
                    Label("@\(credential.user.login)", systemImage: "person.crop.circle")
                    Spacer()
                    Button("Sign Out", role: .destructive) { Task { await requester.signOut() } }
                        .buttonStyle(.borderless)
                }
            } footer: {
                if credential.user.banned {
                    Text("This account is blocked from sending app requests.").foregroundStyle(.red)
                }
            }
        }
    }

    private var submitTitle: String {
        if !hasLink { return String(localized: "Paste Link") }
        if requester.isSigningIn { return String(localized: "Signing in…") }
        if requester.credential?.user.banned == true { return String(localized: "Requests Blocked") }
        if !requester.canSubmit { return String(localized: "Sign in with GitHub") }
        if isExtracting { return String(localized: "Reading Source…") }
        if isSubmitting { return isSourceRequest ? String(localized: "Sending \(batchCompleted) of \(batchTotal)…") : String(localized: "Sending…") }
        if needsAppSelection { return String(localized: "Read Source") }
        if isSourceRequest {
            let count = sourceSelection.selectedIDs.count
            return count == 1 ? String(localized: "Send 1 App Request") : String(localized: "Send \(count) App Requests")
        }
        return String(localized: "Send Request")
    }

    @ViewBuilder private var requestDetailsSection: some View {
        Section {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(requestCategories, id: \.self) { category in
                            categoryChip(category).id(category)
                        }
                    }
                    .modifier(RequestGlassGroup())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }
                .onAppear { proxy.scrollTo(draft.category) }
            }
            .listRowInsets(EdgeInsets())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("request.category")
        } header: {
            Text("Suggested category")
        }
        Section {
            TextField(draft.method == .github ? "App name (optional)" : "App name", text: $draft.name)
                .focused($focusedField, equals: .name)
                .accessibilityIdentifier("request.name")
            TextField(draft.method == .github ? "Notes about your request (optional)" : "About the app or your request",
                      text: $draft.description, axis: .vertical)
                .lineLimit(3...6)
                .focused($focusedField, equals: .description)
                .accessibilityIdentifier("request.description")
            if draft.description.utf16.count > 2_000 {
                Text("Shorten the description to 2,000 characters.").font(.footnote).foregroundStyle(.red)
            }
            if draft.name.utf16.count > 120 {
                Text("Shorten the app name to 120 characters.").font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Request Details")
        } footer: {
            Text(draft.method == .github
                 ? "Leave these blank to use the project name from your link."
                 : "This type of link needs a name and a description.")
        }
    }

    private func categoryChip(_ category: String) -> some View {
        let selected = category == draft.category
        return Button { draft.category = category } label: {
            Text(category)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .modifier(RequestSelectionSurface(color: controlColor, selected: selected, shape: Capsule()))
                .frame(minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func categoryPicker(selection: Binding<String>) -> some View {
        let category = selection.wrappedValue
        let value = category.isEmpty ? Text("Choose a category") : Text(category)
        return AppMenuPicker("Suggested category", value: value, selection: selection) {
            Text("Choose a category").tag("")
            ForEach(requestCategories, id: \.self) { Text($0).tag($0) }
        }
    }

    private var sourceAppsSection: some View {
        let shown = sourceSelection.shown
        return Section {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search apps, developers or bundle IDs", text: $sourceSelection.query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .search)
                    .accessibilityIdentifier("request.apps.search")
                if !sourceSelection.query.isEmpty {
                    Button { sourceSelection.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Clear app search")
                }
            }
            HStack {
                Button("Select Shown") { sourceSelection.selectShown() }
                    .buttonStyle(.borderless)
                Spacer()
                Button("Deselect Shown") { sourceSelection.deselectShown() }
                    .buttonStyle(.borderless)
            }
            if shown.isEmpty {
                Text("No apps match your search.").foregroundStyle(.secondary)
            }
            ForEach(shown) { app in sourceAppRow(app) }
        } header: {
            Text("Source Apps · \(sourceSelection.selectedIDs.count) selected")
        } footer: {
            Text("Showing \(shown.count) of \(sourceSelection.candidates.count) apps. Choose multiple apps and a category for each. Each request needs administrator approval. Search keeps your selections; unsent choices are kept if sending stops.")
        }
    }

    private func sourceAppRow(_ app: RepoImportCandidate) -> some View {
        let selected = sourceSelection.selectedIDs.contains(app.id)
        let receipt = sourceSelection.receipts[app.id]
        return VStack(alignment: .leading, spacing: 8) {
            Button { sourceSelection.toggle(app) } label: {
                HStack(spacing: 12) {
                    AppIconView(url: app.iconURL, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.headline).foregroundStyle(.primary)
                        if !app.developer.isEmpty { Text(app.developer).font(.caption).foregroundStyle(.secondary) }
                        Text(app.bundleID).font(.caption2).foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: receipt != nil ? "checkmark.seal.fill" : selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3).foregroundStyle(selected || receipt != nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(!sourceSelection.canSelect(app))
            .accessibilityLabel("\(app.name), \(app.bundleID)")
            .accessibilityValue(receipt != nil ? "Sent" : selected ? "Selected" : "Not selected")
            .accessibilityAddTraits(selected ? .isSelected : [])
            if let receipt {
                Text("Request #\(receipt.id) received for review").font(.caption).foregroundStyle(.secondary)
            } else if !AppRequestSubmission.isValidSelector(app.id) {
                Text("Unsupported app identifier").font(.caption).foregroundStyle(.secondary)
            } else if selected {
                categoryPicker(selection: Binding(
                    get: { sourceSelection.categories[app.id] ?? "" },
                    set: { sourceSelection.setCategory($0, for: app) }
                ))
                .accessibilityLabel("Suggested category for \(app.name)")
            }
        }
        .padding(.vertical, 4)
    }

    private var sourcePrompt: String {
        switch draft.method {
        case .github: String(localized: "https://github.com/owner/project or owner/project")
        case .repository: "https://example.com/repo.json"
        case .directURL: String(localized: "HTTPS download link for the IPA")
        case .telegram: "https://t.me/channel/123"
        }
    }

    private var sourceError: String {
        // An unrecognized link starts as GitHub; ask for its type instead of rejecting it.
        if draft.method == .github, let host = CatalogClient.secureURL(draft.sourceURL)?.host?.lowercased(),
           !["github.com", "www.github.com"].contains(host) {
            return String(localized: "Choose the type of this link above.")
        }
        do { _ = try AppRequestSubmission.normalizedSource(draft.sourceURL, method: draft.method); return "" }
        catch { return error.localizedDescription }
    }

    private func changeSource(_ text: String) {
        if isSourceRequest && draft.sourceURL != text { sourceSelection = SourceAppRequestSelection() }
        draft.changeSource(text)
        if let method = AppRequestMethod.detected(from: text) { draft.method = method }
    }

    private func selectMethod(_ method: AppRequestMethod) {
        guard !isBusy, method != draft.method else { return }
        draft.method = method
    }

    private func pasteLink() {
        let clipboard = UIPasteboard.general
        let text = (clipboard.string ?? clipboard.url?.absoluteString ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            alertMessage = String(localized: "Copy the app's link first, then paste it here.")
            return
        }
        changeSource(text)
    }

    private func canPerformLinkAction(waiting: Bool) -> Bool {
        guard AppRequestClient.shared.isConfigured, requester.credential?.user.banned != true else { return false }
        guard requester.canSubmit else { return true }
        return !waiting && (needsAppSelection ? validSource != nil : canSubmit)
    }

    private func refreshCategories() async {
        let categories: [String]
        if catalog.activeSource.isManagedCatalog {
            categories = catalog.browseIndex?.orderedCategories ?? []
        } else {
            categories = await CatalogClient.shared.cachedCatalog(for: .builtIn)?.orderedCategories ?? []
        }
        guard !Task.isCancelled else { return }
        if !categories.isEmpty, categories != requestCategories { requestCategories = categories }
        if !requestCategories.contains(draft.category) { draft.category = requestCategories.first ?? "" }
        if !sourceSelection.sourceURL.isEmpty {
            sourceSelection.load(sourceSelection.candidates, sourceURL: sourceSelection.sourceURL,
                                 allowedCategories: requestCategories, defaultCategory: draft.category)
        }
    }

    private func sendRequest() async {
        guard !isBusy, retryUntil.map({ $0 <= Date() }) ?? true, requester.canSubmit,
              let credential = requester.credential else { return }
        isSubmitting = true
        batchCompleted = 0
        batchTotal = isSourceRequest ? sourceSelection.selectedIDs.count : 0
        defer { isSubmitting = false }
        do {
            if isSourceRequest {
                guard hasLoadedSource else { return }
                let submissions = try sourceSelection.submissions(allowedCategories: requestCategories)
                batchTotal = submissions.count
                batchCompleted = 0
                for submission in submissions {
                    let receipt = try await AppRequestClient.shared.submit(submission, requester: credential)
                    if let identifier = submission.selector { sourceSelection.record(receipt, for: identifier) }
                    batchCompleted += 1
                }
                alertMessage = String(localized: "All \(batchCompleted) app requests were received for administrator review. Nothing is published until approved.")
                return
            }
            let submission = try draft.submission.validated(requireSelectedApp: true)
            let receipt = try await AppRequestClient.shared.submit(submission, requester: credential)
            draft = AppRequestDraft(method: draft.method, category: draft.category)
            alertMessage = receipt.duplicate
                ? String(localized: "This request was already received. Request #\(receipt.id) is available for administrator review.")
                : String(localized: "Request #\(receipt.id) was sent for review. The app will appear only after an administrator approves and publishes it.")
        } catch AppRequestError.rateLimited(let seconds) {
            retryUntil = Date().addingTimeInterval(TimeInterval(seconds))
            alertMessage = batchFailureMessage(AppRequestError.rateLimited(seconds).localizedDescription)
        } catch AppRequestError.signInRequired {
            requester.invalidate()
            alertMessage = batchFailureMessage(AppRequestError.signInRequired.localizedDescription)
        } catch AppRequestError.requestsBlocked(let message) {
            await requester.refresh()
            alertMessage = batchFailureMessage(message)
        } catch { alertMessage = batchFailureMessage(error.localizedDescription) }
    }

    private func batchFailureMessage(_ message: String) -> String {
        guard isSourceRequest else { return message }
        return String(localized: "Received \(batchCompleted) of \(batchTotal) requests. Unsent apps and their categories are kept. \(message)")
    }

    private func beginExtraction() {
        guard !isBusy, let url = validSource, draft.method == .repository else { return }
        extractionGeneration += 1
        let generation = extractionGeneration
        isExtracting = true
        extractionTask = Task {
            defer { if generation == extractionGeneration { isExtracting = false; extractionTask = nil } }
            do {
                let apps = try await SourceImportClient.shared.extractRepository(url)
                guard !Task.isCancelled, generation == extractionGeneration, draft.method == .repository,
                      validSource == url else { return }
                guard apps.contains(where: { AppRequestSubmission.isValidSelector($0.id) }) else {
                    alertMessage = String(localized: "No compatible apps were found in this source.")
                    return
                }
                sourceSelection.load(apps, sourceURL: url, allowedCategories: requestCategories,
                                     defaultCategory: draft.category)
            } catch {
                if !Task.isCancelled, generation == extractionGeneration { alertMessage = error.localizedDescription }
            }
        }
    }

    private func cancelExtraction() {
        extractionGeneration += 1
        extractionTask?.cancel()
        extractionTask = nil
        isExtracting = false
    }
}

// MARK: - Request Control Styles

/// Interactive glass, tinted when selected. Older systems and the classic theme
/// keep a soft wash with the same outline.
private struct RequestSelectionSurface<Surface: InsettableShape>: ViewModifier {
    @Environment(\.appVisualTheme) private var theme
    let color: Color
    let selected: Bool
    var interactive = true
    let shape: Surface

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *), theme != .ios3 {
            content
                .glassEffect(.regular.tint(selected ? color.opacity(0.35) : nil).interactive(interactive), in: shape)
                .overlay { outline }
        } else {
            content
                .background(selected ? AnyShapeStyle(color.opacity(0.18)) : AnyShapeStyle(Color(uiColor: .quaternarySystemFill)), in: shape)
                .overlay { outline }
        }
    }

    private var outline: some View {
        shape.strokeBorder(color.opacity(selected ? 0.55 : 0), lineWidth: 1).allowsHitTesting(false)
    }
}

/// Renders neighboring glass together, which is cheaper and keeps edges consistent.
private struct RequestGlassGroup: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { GlassEffectContainer(spacing: 0) { content } }
        else { content }
    }
}

/// Tinted glass lets the theme show through; the classic theme keeps its own button.
private struct RequestMainButton: ViewModifier {
    @Environment(\.appVisualTheme) private var theme
    let color: Color

    @ViewBuilder func body(content: Content) -> some View {
        if theme == .ios3 { content.buttonStyle(ClassicButtonStyle()) }
        else { content.buttonStyle(GlassStyle(color: color)) }
    }

    private struct GlassStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled
        let color: Color

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
                .modifier(AppGlassActionSurface(tint: color.opacity(0.32),
                                                fallbackFill: AnyShapeStyle(color.opacity(0.28)),
                                                fallbackForeground: .primary, shape: Capsule()))
                .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
        }
    }
}

private struct RequestReadableWidth: ViewModifier {
    @Environment(\.appVisualTheme) private var theme
    let width: CGFloat
    let maximum: CGFloat

    @ViewBuilder func body(content: Content) -> some View {
        // The classic theme already sets its own margins.
        if theme == .ios3 { content }
        else { content.contentMargins(.horizontal, width > maximum + 40 ? (width - maximum) / 2 : nil, for: .scrollContent) }
    }
}

// MARK: - Request Guidelines

private struct RequestGuidelinesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    row("Use the official GitHub repository", detail: "Ensures reliable and automated updates.",
                        icon: "arrow.up.forward.app", tint: .accentColor)
                    row("Search before submitting", detail: "Duplicate or spam requests may result in submission restrictions.",
                        icon: "exclamationmark.triangle.fill", tint: .orange)
                    row("App Source JSON as fallback", detail: "Only use JSON sources if no direct GitHub repo is available.",
                        icon: "doc.text.magnifyingglass", tint: .secondary)
                }
                .modifier(AppThemedRows())
            }
            .modifier(AppThemedScreen())
            .navigationTitle("Request Guidelines")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ title: LocalizedStringKey, detail: LocalizedStringKey, icon: String, tint: Color) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(tint)
        }
    }
}

private extension AppRequestMethod {
    /// Product and format names stay the same in every language.
    var shortLabel: String {
        switch self {
        case .github: "GitHub"
        case .repository: "JSON"
        case .directURL: "IPA"
        case .telegram: "Telegram"
        }
    }
}
