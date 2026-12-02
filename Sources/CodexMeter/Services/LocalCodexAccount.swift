import Foundation

/// The ChatGPT account the local Codex CLI is signed in to, read from `$CODEX_HOME/auth.json`
/// (default `~/.codex`) without any network call. Its alias comes from codex-auth's registry
/// (`$CODEX_HOME/accounts/registry.json`) when codex-auth is used to switch accounts.
///
/// `codex app-server` reads auth.json once at start, so after `codex-auth switch` it keeps
/// reporting the previous account's quota: AppState compares `accountId` with the one the
/// running app-server started under and restarts it when they differ. Token refreshes rewrite
/// auth.json too but keep the account id, so they never cause a restart.
struct LocalCodexAccount: Equatable {
    let accountId: String
    let email: String?
    let alias: String?

    var label: String {
        switch (alias, email) {
        case let (alias?, email?): return "\(alias) · \(email)"
        case let (alias?, nil): return alias
        case let (nil, email?): return email
        default: return accountId
        }
    }

    static var codexHome: URL {
        if let env = ProcessInfo.processInfo.environment["CODEX_HOME"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }

    static func current() -> LocalCodexAccount? {
        let home = codexHome
        guard let data = try? Data(contentsOf: home.appendingPathComponent("auth.json")),
              let auth = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let tokens = auth["tokens"] as? [String: Any]
        let claims = (tokens?["id_token"] as? String).flatMap(jwtPayload)
        let openai = claims?["https://api.openai.com/auth"] as? [String: Any]
        let email = claims?["email"] as? String
        let accountId = (tokens?["account_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? openai?["chatgpt_account_id"] as? String
            ?? email
        guard let accountId else { return nil } // API-key login or unreadable file
        return LocalCodexAccount(accountId: accountId, email: email, alias: alias(in: home, accountId: accountId, email: email))
    }

    private static func alias(in home: URL, accountId: String, email: String?) -> String? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent("accounts/registry.json")),
              let registry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accounts = registry["accounts"] as? [[String: Any]] else { return nil }
        let match = accounts.first { $0["chatgpt_account_id"] as? String == accountId }
            ?? accounts.first { email != nil && $0["email"] as? String == email }
        return (match?["alias"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func jwtPayload(_ jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}
