// MARK: - Browser sign-in callback markers

enum OAuthCallbackFragment {
    /// A trailing # or an inert redirect marker carries no authentication data.
    /// Codes and state are accepted only from the verified callback's query.
    static func isAllowed(_ fragment: String?) -> Bool {
        switch fragment {
        case nil, "", "_", "_=_": true
        default: false
        }
    }
}
