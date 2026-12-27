import SwiftUI

// MARK: - My Requests Screen

struct MyRequestsScreen: View {
    @Environment(\.winterSnowScene) private var winterSnowScene

    // MARK: - View

    @ObservedObject private var history = MyRequestsStore.shared
    var body: some View {
        MyRequestsList(requests: history.requests, error: history.error)
            .navigationTitle("My Requests")
            .overlay { if history.isRefreshing { ProgressView().padding().background(.regularMaterial, in: Capsule()) } }
            .task { await history.refresh() }
            .refreshable {
                await MainActor.run { winterSnowScene?.refreshSnow() }
                await AppRefreshFeedback.perform { await history.refresh() }
            }
    }
}

// MARK: - My Requests List

struct MyRequestsList: View {

    // MARK: - Properties

    let requests: [SavedAppRequest]
    let error: String?

    // MARK: - View

    var body: some View {
        List {
            Section {
                if !requests.isEmpty, let error { Text(error).font(.caption).foregroundStyle(.red) }
                ForEach(requests) { request in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack { Text(request.name).font(.headline); Spacer(); Text("#\(request.id)").font(.caption).foregroundStyle(.secondary) }
                        Text(request.statusLabel).font(.subheadline.weight(.semibold))
                            .foregroundStyle(request.status == "rejected" ? Color.red : Color.accentColor)
                        Text(request.category).font(.caption).foregroundStyle(.secondary)
                        Text(request.submittedAt, style: .date).font(.caption).foregroundStyle(.secondary)
                        if let reason = request.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Label("Administrator reply", systemImage: "bubble.left.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(reason)
                                    .font(.subheadline)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(10)
                            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityElement(children: .combine)
                        }
                        if let checked = request.checkedAt {
                            Text("Last checked \(checked.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2).foregroundStyle(.secondary)
                        } else if request.trackingToken == nil {
                            Text("Received for review. Live tracking is not available for this receipt.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 5)
                }
            }
            .modifier(AppThemedRows())
        }
        .modifier(AppThemedScreen())
        .overlay {
            if requests.isEmpty {
                ContentUnavailableView {
                    Label("No Requests Yet", systemImage: "tray")
                } description: {
                    if let error {
                        Text(error)
                            .foregroundStyle(.red)
                    }
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea(.container, edges: .vertical)
                    .allowsHitTesting(false)
            }
        }
    }
}
