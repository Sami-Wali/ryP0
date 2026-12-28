import SwiftUI

// MARK: - Request App Screen

struct RequestAppScreen: View {

    // MARK: - Dependencies and State

    @Environment(\.appVisualTheme) private var visualTheme
    @Environment(\.appTabIsActive) private var isTabActive
    @EnvironmentObject private var catalog: CatalogStore
    @StateObject private var requester = RequestUserSession.shared
    @State private var draft = AppRequestDraft()
    @State private var draftsByMethod: [AppRequestMethod: AppRequestDraft] = [:]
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
    @State private var guidelinesExpanded = false
    @FocusState private var focusedField: Field?

    // MARK: - Initialization

    init(draft: AppRequestDraft = AppRequestDraft(), sourceSelection: SourceAppRequestSelection = SourceAppRequestSelection()) {
        _draft = State(initialValue: draft)
        _sourceSelection = State(initialValue: sourceSelection)
    }

    private enum Field { case source, name, description, search }

    private var isBusy: Bool { isSubmitting || isExtracting || requester.isSigningIn }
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
                Group {
                Section {
                    Label("Suggest an app for the ryP0 catalog. An administrator reviews each request before publishing it.",
                          systemImage: "person.crop.circle.badge.checkmark")
                        .foregroundStyle(.secondary)
                    if !AppRequestClient.shared.isConfigured {
                        Label("App requests are currently unavailable in this build.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    }
                }

                accountSection

                requestGuidelinesSection

                Section {
                    AppMenuPicker("Request from", value: Text(draft.method.label),
                                  selection: Binding(get: { draft.method }, set: selectMethod)) {
                        ForEach(AppRequestMethod.allCases) { Text($0.label).tag($0) }
                    }
                    .accessibilityIdentifier("request.method")
                    HStack(spacing: 0) {
                        TextField(sourcePrompt, text: Binding(get: { draft.sourceURL }, set: changeSource))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .focused($focusedField, equals: .source)
                            .accessibilityIdentifier("request.source")
                        SourceLinkButtons(text: Binding(get: { draft.sourceURL }, set: changeSource))
                    }
                    .modifier(SourceLinkRowLayout())
                    if hasLoadedSource {
                        Button("Reload Source") { beginExtraction() }
                            .disabled(validSource == nil)
                    }
                } header: {
                    Text("Source")
                } footer: {
                    if focusedField != .source, !draft.sourceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       validSource == nil {
                        Text(sourceError).foregroundStyle(.red)
                    }
                }

                if hasLoadedSource { sourceAppsSection }

                if !isSourceRequest { requestDetailsSection }
                }
                .modifier(AppThemedRows())
            }
            .modifier(AppClassicFormLayout())
            .modifier(AppThemedScreen())
            .disabled(isBusy)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Request App")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        MyRequestsScreen()
                    } label: {
                        Image(systemName: "tray")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(visualTheme == .ios3 ? Color.white : Color.accentColor)
                            .modifier(AppToolbarLabel())
                            .frame(width: visualTheme == .ios3 ? 44 : 34,
                                   height: visualTheme == .ios3 ? 44 : 34)
                    }
                    .accessibilityLabel("My Requests")
                    .accessibilityHint("View your submitted app requests and administrator replies")
                    .accessibilityIdentifier("request.myRequests")
                }
                .appToolbarBackground(visualTheme)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let waiting = !needsAppSelection && (retryUntil.map { $0 > context.date } ?? false)
                    VStack(spacing: 8) {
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
                                if !requester.canSubmit { Task { await requester.signIn() } }
                                else if needsAppSelection { beginExtraction() }
                                else { Task { await sendRequest() } }
                            } label: {
                                HStack {
                                    if isBusy { ProgressView() }
                                    Text(submitTitle)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .modifier(AppGlassProminentButton())
                            .buttonBorderShape(.capsule)
                            .controlSize(.large)
                            .disabled(isBusy || !AppRequestClient.shared.isConfigured
                                      || requester.credential?.user.banned == true
                                      || (requester.canSubmit && (waiting || (needsAppSelection ? validSource == nil : !canSubmit))))
                            .accessibilityIdentifier("request.submit")
                        }
                    }
                    .padding(.horizontal, visualTheme == .ios3 ? 12 : 20)
                    .padding(.vertical, 8)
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
            .alert("App Request", isPresented: Binding(
                get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK") { alertMessage = nil }
            } message: { Text(alertMessage ?? "") }
        }
    }

    // MARK: - Supporting Views and Actions

    private var accountSection: some View {
                Section {
                    if let credential = requester.credential, credential.isValid {
                        Label("@\(credential.user.login)", systemImage: "person.crop.circle")
                        if credential.user.banned {
                            Text("This account is blocked from sending app requests.").foregroundStyle(.red)
                        }
                        Button("Sign Out", role: .destructive) { Task { await requester.signOut() } }
                    } else {
                        Button { focusedField = nil; Task { await requester.signIn() } } label: {
                            HStack {
                                Image("github-symbol").renderingMode(.template).resizable().scaledToFit().frame(width: 22, height: 22)
                                Text("Sign in with GitHub")
                                if requester.isSigningIn { ProgressView() }
                            }
                        }
                        .accessibilityIdentifier("request.sign-in")
                    }
                    if let error = requester.error { Text(error).font(.footnote).foregroundStyle(.red) }
                } header: {
                    Text("GitHub Account")
                } footer: {
                    Text("Sign in to send requests.")
                }
    }

    private var requestGuidelinesSection: some View {
        Section {
            DisclosureGroup(isExpanded: $guidelinesExpanded) {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Use the official GitHub repository")
                            .font(.headline)
                        Text("Ensures reliable and automated updates.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "arrow.up.forward.app")
                        .foregroundStyle(Color.accentColor)
                }
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Search before submitting")
                            .font(.headline)
                        Text("Duplicate or spam requests may result in submission restrictions.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("App Source JSON as fallback")
                            .font(.headline)
                        Text("Only use JSON sources if no direct GitHub repo is available.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "doc.text.magnifyingglass")
                        .foregroundStyle(.secondary)
                }
            } label: {
                Text("Request Guidelines")
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
            .accessibilityIdentifier("request.guidelines")
        }
    }

    private var submitTitle: String {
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

    private var requestDetailsSection: some View {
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
            categoryPicker(selection: $draft.category)
                .accessibilityIdentifier("request.category")
        } header: {
            Text("Request Details")
        } footer: {
            Text(draft.method == .github
                 ? "Name and notes are optional. If left blank, the project name from your link identifies the request. Choose a suggested category; the administrator reviews the app before publishing."
                 : "A name, description and suggested category are required. The administrator makes the final publishing and update choices.")
        }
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
        do { _ = try AppRequestSubmission.normalizedSource(draft.sourceURL, method: draft.method); return "" }
        catch { return error.localizedDescription }
    }

    private func changeSource(_ text: String) {
        if isSourceRequest && draft.sourceURL != text { sourceSelection = SourceAppRequestSelection() }
        draft.changeSource(text)
    }

    private func selectMethod(_ method: AppRequestMethod) {
        guard !isBusy, method != draft.method else { return }
        draftsByMethod[draft.method] = draft
        var next = draftsByMethod[method] ?? AppRequestDraft(method: method, category: draft.category)
        if !requestCategories.contains(next.category) { next.category = requestCategories.first ?? "" }
        draft = next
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
            draftsByMethod.removeValue(forKey: draft.method)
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
