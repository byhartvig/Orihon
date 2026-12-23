import Foundation

/// What is in the code a Bogreol shows on the web: `orihon://signin?server=books.example.com&code=…`. The code works once, for a few minutes.
nonisolated struct SignInLink: Hashable, Sendable {
    let server: URL
    let code: String

    init?(_ text: String) {
        guard let link = URLComponents(string: text), link.scheme == "orihon", link.host == "signin" else { return nil }
        func value(_ name: String) -> String? { link.queryItems?.first { $0.name == name }?.value }
        guard let server = value("server").flatMap({ Server.address(from: $0) }), let code = value("code"), !code.isEmpty else { return nil }
        (self.server, self.code) = (server, code)
    }

    /// As one would say it.
    var name: String { server.host() ?? server.absoluteString }
}
