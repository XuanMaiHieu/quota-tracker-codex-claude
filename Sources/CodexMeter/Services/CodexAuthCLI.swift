import Foundation

/// Local, versioned interface to `codex-auth`.  This deliberately owns every
/// subprocess call: the registry is a shared file and its CLI is designed for
/// serial GUI callers.
struct CodexAuthAccount: Codable, Identifiable, Equatable {
    let accountKey: String
    let email: String?
    let alias: String?
    let accountName: String?
    let plan: String?
    let active: Bool
    let lastUsedAt: Int?
    let usage: CodexAuthUsage?

    enum CodingKeys: String, CodingKey {
        case accountKey = "account_key", email, alias, accountName = "account_name", plan, active, lastUsedAt = "last_used_at", usage
    }

    var id: String { accountKey }
    var name: String { alias ?? accountName ?? email ?? accountKey }
    var label: String {
        var text = email.map { "\(name) · \($0)" } ?? name
        if let plan, !plan.isEmpty { text += " (\(plan))" }
        return text
    }
    var usageLabel: String? {
        let parts = [usage?.primary?.usedPercent.map { "5H \(Self.percent($0))" }, usage?.secondary?.usedPercent.map { "W \(Self.percent($0))" }]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func percent(_ value: Double) -> String {
        value.rounded() == value ? "\(Int(value))%" : "\(String(format: "%.1f", value))%"
    }
}

struct CodexAuthUsage: Codable, Equatable {
    let source: String?
    let updatedAt: Int?
    let primary: CodexAuthUsageWindow?
    let secondary: CodexAuthUsageWindow?
    let refresh: CodexAuthUsageRefresh?

    enum CodingKeys: String, CodingKey {
        case source, updatedAt = "updated_at", primary, secondary, refresh
    }
}

struct CodexAuthUsageRefresh: Codable, Equatable {
    let status: String
}

struct CodexAuthUsageWindow: Codable, Equatable {
    let usedPercent: Double?
    let resetsAt: Int?
    enum CodingKeys: String, CodingKey { case usedPercent = "used_percent", resetsAt = "resets_at" }
}

struct CodexAuthList: Codable, Equatable {
    let schemaVersion: Int
    let activeAccountKey: String?
    let accounts: [CodexAuthAccount]
    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", activeAccountKey = "active_account_key", accounts
    }
}

struct CodexAuthRemoveResult: Codable, Equatable {
    let newActiveAccountKey: String?
    enum CodingKeys: String, CodingKey { case newActiveAccountKey = "new_active_account_key" }
}

struct CodexAuthLoginUpdate: Equatable {
    var loginURL: URL?
    var deviceCode: String?
}

enum CodexAuthError: LocalizedError, Equatable {
    case notInstalled
    case invalidAlias(String)
    case command(String)
    case unsupportedSchema(Int)
    case loginTimedOut
    case loginCancelled

    var errorDescription: String? {
        switch self {
        case .notInstalled: return "codex-auth not installed — npm i -g @loongphy/codex-auth"
        case .invalidAlias(let reason): return reason
        case .command(let message): return message
        case .unsupportedSchema(let version): return "Unsupported codex-auth schema_version \(version)"
        case .loginTimedOut: return "Login timed out after 10 minutes"
        case .loginCancelled: return "Login cancelled"
        }
    }
}

actor CodexAuthCLI {
    private enum Launch {
        case direct(String)
        case shell(String)
    }

    private struct CommandResult {
        let status: Int32
        let stdout: Data
        let stderr: String
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var stdout = Data()
        private var stderr = Data()
        func appendStdout(_ data: Data) { lock.lock(); defer { lock.unlock() }; stdout.append(data) }
        func appendStderr(_ data: Data) { lock.lock(); defer { lock.unlock() }; stderr.append(data) }
        func snapshot() -> (Data, String) {
            lock.lock(); defer { lock.unlock() }
            return (stdout, String(data: stderr, encoding: .utf8) ?? "")
        }
    }

    private final class LoginUpdates: @unchecked Sendable {
        private let lock = NSLock()
        private var value = CodexAuthLoginUpdate()

        func consume(_ text: String) -> CodexAuthLoginUpdate? {
            lock.lock(); defer { lock.unlock() }
            if let match = text.range(of: #"https://auth\.openai\.com/[^\s\"')]+"#, options: .regularExpression),
               let url = URL(string: String(text[match])) { value.loginURL = url }
            if let match = text.range(of: #"\b[A-Z0-9]{4,}(?:-[A-Z0-9]{2,})+\b"#, options: .regularExpression) {
                value.deviceCode = String(text[match])
            }
            return value.loginURL != nil || value.deviceCode != nil ? value : nil
        }
    }

    private var commandBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var loginProcess: Process?
    private var loginCancelled = false
    private let environment: [String: String]
    private let searchNativeInstallations: Bool

    /// The injectable environment is also useful for the small CLI integration
    /// harness; the app uses the process environment by default.
    init(environment: [String: String] = ProcessInfo.processInfo.environment, searchNativeInstallations: Bool = true) {
        self.environment = environment
        self.searchNativeInstallations = searchNativeInstallations
    }

    func isInstalled() -> Bool { resolveLaunch() != nil }

    func list(refreshUsage: Bool = false) async throws -> CodexAuthList {
        await acquire()
        defer { release() }
        let result = try await run(arguments: ["list", refreshUsage ? "--api" : "--skip-api", "--json"])
        let list: CodexAuthList = try decodeJSON(result)
        guard list.schemaVersion == 1 else { throw CodexAuthError.unsupportedSchema(list.schemaVersion) }
        return list
    }

    func switchAccount(_ accountKey: String) async throws {
        await acquire()
        defer { release() }
        let result = try await run(arguments: ["switch", accountKey, "--json", "--no-restart-daemon"])
        try validateJSONSuccess(result)
    }

    func remove(_ accountKey: String) async throws -> CodexAuthRemoveResult {
        await acquire()
        defer { release() }
        let result = try await run(arguments: ["remove", accountKey, "--json"])
        return try decodeJSON(result)
    }

    func setAlias(_ alias: String, for accountKey: String) async throws {
        let clean = try Self.validatedAlias(alias)
        await acquire()
        defer { release() }
        let result = try await run(arguments: ["alias", "set", accountKey, clean])
        guard result.status == 0 else { throw CodexAuthError.command(Self.commandMessage(result)) }
    }

    func clearAlias(for accountKey: String) async throws {
        await acquire()
        defer { release() }
        let result = try await run(arguments: ["alias", "clear", accountKey])
        guard result.status == 0 else { throw CodexAuthError.command(Self.commandMessage(result)) }
    }

    /// `login` is intentionally not JSON: codex-auth delegates its interactive
    /// OAuth flow to Codex. We expose only the safe URL/device-code fragments,
    /// never its stdout or token-bearing diagnostic text.
    func login(deviceAuth: Bool, onUpdate: @escaping @Sendable (CodexAuthLoginUpdate) -> Void) async throws {
        await acquire()
        defer { release() }
        guard let launch = resolveLaunch() else { throw CodexAuthError.notInstalled }
        let process = makeProcess(launch: launch, arguments: ["login"] + (deviceAuth ? ["--device-auth"] : []))
        let out = Pipe(), err = Pipe(), updates = LoginUpdates()
        process.standardOutput = out
        process.standardError = err
        let scan: @Sendable (Data) -> Void = { data in
            let text = String(data: data, encoding: .utf8) ?? ""
            if let update = updates.consume(text) { onUpdate(update) }
        }
        out.fileHandleForReading.readabilityHandler = { handle in let data = handle.availableData; if !data.isEmpty { scan(data) } }
        err.fileHandleForReading.readabilityHandler = { handle in let data = handle.availableData; if !data.isEmpty { scan(data) } }
        loginCancelled = false
        loginProcess = process
        do { try process.run() } catch {
            loginProcess = nil
            throw CodexAuthError.command("Could not start codex-auth: \(error.localizedDescription)")
        }
        let deadline = Date().addingTimeInterval(600)
        while process.isRunning {
            try Task.checkCancellation()
            if loginCancelled { terminateProcessTree(process); throw CodexAuthError.loginCancelled }
            if Date() >= deadline { terminateProcessTree(process); throw CodexAuthError.loginTimedOut }
            try await Task.sleep(for: .milliseconds(100))
        }
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        loginProcess = nil
        if loginCancelled { throw CodexAuthError.loginCancelled }
        guard process.terminationStatus == 0 else {
            // Do not surface login output: it can contain a one-time OAuth URL.
            throw CodexAuthError.command("Login failed (codex-auth exited \(process.terminationStatus))")
        }
    }

    func cancelLogin() {
        loginCancelled = true
        if let loginProcess { terminateProcessTree(loginProcess) }
    }

    static func validatedAlias(_ alias: String) throws -> String {
        let clean = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw CodexAuthError.invalidAlias("Name cannot be empty") }
        guard clean.count <= 32 else { throw CodexAuthError.invalidAlias("Name must be 32 characters or fewer") }
        return clean
    }

    private func acquire() async {
        if !commandBusy { commandBusy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty { commandBusy = false } else { waiters.removeFirst().resume() }
    }

    private func run(arguments: [String]) async throws -> CommandResult {
        guard let launch = resolveLaunch() else { throw CodexAuthError.notInstalled }
        let process = makeProcess(launch: launch, arguments: arguments)
        let stdout = Pipe(), stderr = Pipe(), collector = Collector()
        process.standardOutput = stdout
        process.standardError = stderr
        stdout.fileHandleForReading.readabilityHandler = { handle in let data = handle.availableData; if !data.isEmpty { collector.appendStdout(data) } }
        stderr.fileHandleForReading.readabilityHandler = { handle in let data = handle.availableData; if !data.isEmpty { collector.appendStderr(data) } }
        do { try process.run() } catch { throw CodexAuthError.command("Could not start codex-auth: \(error.localizedDescription)") }
        while process.isRunning { try await Task.sleep(for: .milliseconds(25)) }
        stdout.fileHandleForReading.readabilityHandler = nil
        stderr.fileHandleForReading.readabilityHandler = nil
        // The handlers may not have seen the last chunk before exit: drain what is left,
        // otherwise a large `list --json` can arrive cut short.
        collector.appendStdout(stdout.fileHandleForReading.readDataToEndOfFile())
        collector.appendStderr(stderr.fileHandleForReading.readDataToEndOfFile())
        let captured = collector.snapshot()
        return CommandResult(status: process.terminationStatus, stdout: captured.0, stderr: captured.1)
    }

    private func makeProcess(launch: Launch, arguments: [String]) -> Process {
        let process = Process()
        switch launch {
        case .direct(let path):
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
        case .shell(let path):
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            // $0 is the shim path, so zsh never needs to re-resolve it.
            process.arguments = ["-lc", "exec \"$0\" \"$@\"", path] + arguments
        }
        var environment = self.environment
        var pathParts = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        if let codex = codexPath() {
            pathParts.insert(URL(fileURLWithPath: codex).deletingLastPathComponent().path, at: 0)
        }
        pathParts.append(contentsOf: ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin"])
        environment["PATH"] = Array(NSOrderedSet(array: pathParts)).compactMap { $0 as? String }.joined(separator: ":")
        environment["NO_COLOR"] = "1"
        process.environment = environment
        return process
    }

    /// Resolving `codex` may run a login shell; do it once, not on every codex-auth call.
    private var cachedCodexPath: String??
    private func codexPath() -> String? {
        if let cachedCodexPath { return cachedCodexPath }
        let found = CodexServerManager.resolvedCodexPathForChildProcess()
        cachedCodexPath = .some(found)
        return found
    }

    private func resolveLaunch() -> Launch? {
        let fm = FileManager.default
        if let configured = environment["CODEXMETER_CODEX_AUTH"], configured.hasPrefix("/"), fm.isExecutableFile(atPath: configured) {
            return .direct(configured)
        }
        let home = fm.homeDirectoryForCurrentUser.path
        if searchNativeInstallations {
            let nativeRoots = [home + "/.nvm/versions/node", "/opt/homebrew/lib/node_modules", "/usr/local/lib/node_modules"]
            for root in nativeRoots {
                if let found = nativeBinary(under: root, nvmRoot: root.hasSuffix("/.nvm/versions/node")) { return .direct(found) }
            }
        }
        var dirs = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        dirs.append(contentsOf: ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin"])
        for dir in dirs {
            let candidate = (dir as NSString).appendingPathComponent("codex-auth")
            if fm.isExecutableFile(atPath: candidate) { return .shell(candidate) }
        }
        return nil
    }

    private func nativeBinary(under root: String, nvmRoot: Bool) -> String? {
        let fm = FileManager.default
        let bases: [String]
        if nvmRoot {
            bases = (try? fm.contentsOfDirectory(atPath: root))?.map { root + "/\($0)/lib/node_modules" } ?? []
        } else { bases = [root] }
        for base in bases {
            let package = base + "/@loongphy/codex-auth/node_modules"
            guard let children = try? fm.contentsOfDirectory(atPath: package) else { continue }
            for child in children where child.hasPrefix("@loongphy/codex-auth-darwin-") {
                let binary = package + "/\(child)/bin/codex-auth"
                if fm.isExecutableFile(atPath: binary) { return binary }
            }
        }
        return nil
    }

    private func decodeJSON<T: Decodable>(_ result: CommandResult) throws -> T {
        if result.status != 0 { try throwJSONError(result.stdout, fallback: result.stderr) }
        do { return try JSONDecoder().decode(T.self, from: result.stdout) }
        catch { throw CodexAuthError.command("codex-auth returned invalid JSON") }
    }

    private func validateJSONSuccess(_ result: CommandResult) throws {
        if result.status != 0 { try throwJSONError(result.stdout, fallback: result.stderr) }
        struct Schema: Decodable { let schemaVersion: Int; enum CodingKeys: String, CodingKey { case schemaVersion = "schema_version" } }
        let schema: Schema = try decodeJSON(result)
        guard schema.schemaVersion == 1 else { throw CodexAuthError.unsupportedSchema(schema.schemaVersion) }
    }

    private func throwJSONError(_ data: Data, fallback: String) throws -> Never {
        struct Document: Decodable { let error: Detail?; struct Detail: Decodable { let code: String?; let message: String? } }
        if let document = try? JSONDecoder().decode(Document.self, from: data), let message = document.error?.message { throw CodexAuthError.command(message) }
        throw CodexAuthError.command(fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "codex-auth command failed" : fallback.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func commandMessage(_ result: CommandResult) -> String {
        let text = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "codex-auth command failed" : text
    }

    private func terminateProcessTree(_ process: Process) {
        let pid = process.processIdentifier
        // codex-auth may have spawned `codex login`; terminate descendants before
        // the parent.  Repeating pgrep/pkill covers the usual two-level tree.
        for _ in 0..<3 {
            let killer = Process()
            killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            killer.arguments = ["-TERM", "-P", "\(pid)"]
            try? killer.run()
            killer.waitUntilExit()
        }
        if process.isRunning { process.terminate() }
    }
}
