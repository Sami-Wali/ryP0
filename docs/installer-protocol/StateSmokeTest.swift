import Foundation

@main
enum InstallerStateSmokeTest {
    static func main() throws {
        func registration(_ id: String, _ name: String, _ formats: String) -> URL {
            URL(string: "ryp0://installer-register?v=1&id=\(id)&name=\(name)&formats=\(formats)")!
        }
        let alpha = RegisteredInstaller.registration(from: registration("com.example.alpha", "Alpha", "ipa"), scheme: "ryp0")!
        let beta = RegisteredInstaller.registration(from: registration("org.example.beta", "Beta", "ipa,tipa"), scheme: "ryp0")!
        var state = InstallerRegistrationState()
        state.enqueue(alpha)
        state.enqueue(beta)
        state.enqueue(alpha)
        precondition(state.requests == [alpha, beta])
        precondition(state.installers.isEmpty)
        precondition(!state.approve(beta))
        state = try JSONDecoder().decode(InstallerRegistrationState.self, from: JSONEncoder().encode(state))
        precondition(state.pending == alpha)
        precondition(state.cancel(alpha))
        precondition(state.pending == beta)
        precondition(state.approve(beta))
        precondition(state.installers == [beta])
        state.enqueue(alpha)
        precondition(state.approve(alpha))
        precondition(state.installers.filter { $0.formats.contains("ipa") }.count == 2)
        precondition(state.installers.filter { $0.formats.contains("tipa") } == [beta])
        state.enqueue(beta)
        precondition(state.pending == nil)
        let replacement = RegisteredInstaller(id: beta.id, name: "Different", formats: ["ipa"])!
        state.enqueue(replacement)
        precondition(state.installers.contains(beta))
        precondition(state.cancel(replacement))
        precondition(state.installers.contains(beta))
        let package = "https://example.com/My%20App.ipa?sig=a%2Bb%3Dc&raw=x+y&token=%2520#download"
        for installer in [alpha, beta] {
            let link = installer.installURL(package: package, format: "ipa")!
            precondition(link.scheme == installer.id)
            precondition(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value == package)
        }
        precondition(alpha.installURL(package: package, format: "tipa") == nil)
        precondition(beta.installURL(package: package, format: "tipa") != nil)
        precondition(beta.installURL(package: "https://user:secret@example.com/a.ipa", format: "ipa") == nil)
        precondition(beta.installURL(package: "http://example.com/a.ipa", format: "ipa") == nil)
        state.disconnect(beta)
        precondition(state.disconnected == [beta] && !state.installers.contains(beta))
        state.enqueue(beta)
        precondition(state.approve(beta) && state.disconnected.isEmpty)
        for bad in [
            "ryp0://installer-register?v=2&id=com.example.alpha&name=A&formats=ipa",
            "ryp0://installer-register?v=1&id=tel&name=A&formats=ipa",
            "ryp0://installer-register?v=1&id=com.example.alpha%0A&name=A&formats=ipa",
            "ryp0://installer-register?v=1&id=com.ry0.ryp0&name=A&formats=ipa",
            "ryp0://installer-register?v=1&id=com.example.alpha&name=A&formats=ipa,ipa",
            "ryp0://installer-register?v=1&id=com.example.alpha&name=A&formats=ipa&v=1",
            "ryp0://installer-register?v=1&id=com.example.alpha&name=A&formats=zip",
            "ryp0://installer-register?v=1&id=com.example.alpha&name=A&formats=ipa#fragment"
        ] {
            precondition(RegisteredInstaller.registration(from: URL(string: bad)!, scheme: "ryp0") == nil, bad)
        }
        let reloaded = try JSONDecoder().decode(InstallerRegistrationState.self, from: JSONEncoder().encode(state))
        precondition(reloaded == state)
        print("PASS: two providers, FIFO, pending restart, consent, duplicate handling, replacement cancellation, formats, URL roundtrip, disconnect/reconnect, malformed URLs, persistence")
    }
}
