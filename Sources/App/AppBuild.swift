/// Build-time identity, never enabled by changing Info.plist at runtime.
// MARK: - Build Variant

enum AppBuild {
    static var isAdmin: Bool {
        false
    }
}
