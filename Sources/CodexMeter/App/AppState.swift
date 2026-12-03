import Foundation
import Combine

@MainActor
final class AppState: ObservableObject {
    @Published var usage: UsageState = .notConnected
    @Published var claudeUsage: UsageState = .notConnected
    @Published var agy = AgyState()
    @Published var codexServer = CodexServerState()
    /// Account the local Codex CLI is signed in to (changes with `codex-auth switch`).
    @Published var localCodexAccount: LocalCodexAccount?
    /// Saved accounts returned by `codex-auth list --skip-api --json`.
    @Published private(set) var codexAuthAccounts: [CodexAuthAccount] = []
    @Published private(set) var codexAuthAvailable = false
    @Published private(set) var codexAuthError: String?
    @Published private(set) var codexAuthBusy = false
    @Published private(set) var codexAuthRefreshing = false
    @Published private(set) var codexAuthLoginURL: URL?
    @Published private(set) var codexAuthDeviceCode: String?
    @Published private(set) var codexAuthLoginMessage: String?

    let serverManager = CodexServerManager()
    private let claudeUsageService = ClaudeUsageService()
    private let codexAuthCLI = CodexAuthCLI()
    /// Fallback polling interval; overridden by SettingsStore in M5.
    var refreshIntervalSeconds: Double = 30
    private var showCodex = true
    private var showClaude = true
    private var showAgy = true
    private var showCodexServer = true
    private var agyBaseURL = ""
    private var codexServerBaseURL = ""
    private var cancellables: Set<AnyCancellable> = []
    private var pollingTask: Task<Void, Never>?
    private var claudeSnapshotTask: Task<Void, Never>?

    /// How long after boot the OS/network needs to fully settle before it's worth
    /// even trying — a login item can be launched by macOS well before Wi-Fi and
    /// background services are back up, so retries alone weren't enough right after
    /// a restart.
    private static let bootGracePeriodSeconds: Double = 300

    init() {
        serverManager.$connectionStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                self.usage.connectionStatus = status
                if status == .connected {
                    self.fetchQuota()
                }
            }
            .store(in: &cancellables)

        let bootDelay = Self.remainingBootGraceSeconds()
        if bootDelay > 0 {
            Logger.log("Delaying startup by \(Int(bootDelay))s to let the OS finish booting")
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(bootDelay))
                guard let self else { return }
                self.connect()
                self.fetchClaudeUsage()
                self.startPollingLoop()
            }
        } else {
            connect()
            fetchClaudeUsage()
            startPollingLoop()
        }
        refreshCodexAccounts()
    }

    /// `systemUptime` already accounts for time spent before login, so a login-item
    /// launch right after a restart reports a small uptime; a manual launch later in
    /// the day reports an uptime well past the grace period and isn't delayed at all.
    private static func remainingBootGraceSeconds() -> Double {
        max(0, bootGracePeriodSeconds - ProcessInfo.processInfo.systemUptime)
    }

    /// Ties the fallback polling interval and per-provider on/off toggles to Settings.
    func bind(to settings: SettingsStore) {
        settings.$refreshInterval
            .sink { [weak self] interval in
                self?.refreshIntervalSeconds = Double(interval.rawValue)
                self?.startPollingLoop()
            }
            .store(in: &cancellables)

        settings.$showCodex
            .sink { [weak self] enabled in
                guard let self else { return }
                self.showCodex = enabled
                if enabled {
                    self.connect()
                } else {
                    self.serverManager.stop()
                    self.usage.connectionStatus = .connecting
                }
            }
            .store(in: &cancellables)

        settings.$showClaude
            .sink { [weak self] enabled in
                guard let self else { return }
                self.showClaude = enabled
                if enabled {
                    self.fetchClaudeUsage()
                } else {
                    self.claudeUsage.connectionStatus = .connecting
                }
            }
            .store(in: &cancellables)

        // Antigravity (server-agy-api): refetch when toggled, when the URL settles after typing,
        // or when the token is saved/removed.
        settings.$agyBaseURL
            .sink { [weak self] url in self?.agyBaseURL = url }
            .store(in: &cancellables)
        settings.$showAgy
            .sink { [weak self] enabled in
                guard let self else { return }
                self.showAgy = enabled
                if enabled {
                    self.fetchAgy()
                } else {
                    self.agy.connectionStatus = .connecting
                }
            }
            .store(in: &cancellables)
        settings.$agyBaseURL
            .dropFirst()
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.showAgy else { return }
                self.fetchAgy()
            }
            .store(in: &cancellables)
        settings.$agyTokenRevision
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, self.showAgy else { return }
                self.fetchAgy()
            }
            .store(in: &cancellables)

        // Codex Server (server-codex-api): same read-only dashboard polling lifecycle as Antigravity.
        settings.$codexServerBaseURL
            .sink { [weak self] url in self?.codexServerBaseURL = url }
            .store(in: &cancellables)
        settings.$showCodexServer
            .sink { [weak self] enabled in
                guard let self else { return }
                self.showCodexServer = enabled
                if enabled {
                    self.fetchCodexServer()
                } else {
                    self.codexServer.connectionStatus = .connecting
                }
            }
            .store(in: &cancellables)
        settings.$codexServerBaseURL
            .dropFirst()
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.showCodexServer else { return }
                self.fetchCodexServer()
            }
            .store(in: &cancellables)
        settings.$codexServerTokenRevision
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, self.showCodexServer else { return }
                self.fetchCodexServer()
            }
            .store(in: &cancellables)
    }

    /// Connects to the real `codex app-server`; a successful handshake triggers
    /// an initial quota fetch (see the `connectionStatus` sink above).
    func connect() {
        Task { await serverManager.start() }
    }

    func refresh() {
        if showCodex {
            if usage.connectionStatus == .connected {
                fetchQuota()
            } else {
                connect()
            }
        }
        if showClaude {
            fetchClaudeUsage(manual: true)
        }
        if showAgy {
            fetchAgy()
        }
        if showCodexServer {
            fetchCodexServer()
        }
        refreshCodexAccounts()
    }

    /// Refreshes only codex-auth's local registry (no account/usage API calls).
    func refreshCodexAccounts() {
        // A sign-in holds codex-auth for up to 10 minutes; poll ticks must not queue up behind it.
        guard !codexAuthBusy, !codexAuthRefreshing else { return }
        Task { [weak self] in await self?.loadCodexAccounts(afterMutation: false) }
    }

    /// Fetch fresh quota for saved accounts when the picker is opened.
    func refreshCodexAccountUsage() {
        guard !codexAuthBusy, !codexAuthRefreshing else { return }
        codexAuthRefreshing = true
        Task { [weak self] in
            guard let self else { return }
            await self.loadCodexAccounts(afterMutation: false, refreshUsage: true)
            self.codexAuthRefreshing = false
        }
    }

    func switchCodexAccount(_ account: CodexAuthAccount) {
        guard !account.active, !codexAuthBusy, !codexAuthRefreshing else { return }
        runCodexAuthMutation {
            try await self.codexAuthCLI.switchAccount(account.accountKey)
        }
    }

    func renameCodexAccount(_ account: CodexAuthAccount, alias: String) {
        guard !codexAuthBusy else { return }
        runCodexAuthMutation {
            try await self.codexAuthCLI.setAlias(alias, for: account.accountKey)
        }
    }

    func clearCodexAccountAlias(_ account: CodexAuthAccount) {
        guard !codexAuthBusy else { return }
        runCodexAuthMutation {
            try await self.codexAuthCLI.clearAlias(for: account.accountKey)
        }
    }

    func removeCodexAccount(_ account: CodexAuthAccount) {
        guard !codexAuthBusy else { return }
        runCodexAuthMutation {
            _ = try await self.codexAuthCLI.remove(account.accountKey)
        }
    }

    func addCodexAccount(name: String, deviceAuth: Bool) {
        guard !codexAuthBusy else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            do { _ = try CodexAuthCLI.validatedAlias(trimmedName) }
            catch { codexAuthError = error.localizedDescription; return }
        }
        codexAuthBusy = true
        codexAuthError = nil
        codexAuthLoginURL = nil
        codexAuthDeviceCode = nil
        codexAuthLoginMessage = "Waiting for ChatGPT sign-in…"
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.codexAuthCLI.login(deviceAuth: deviceAuth) { [weak self] update in
                    Task { @MainActor in
                        self?.codexAuthLoginURL = update.loginURL ?? self?.codexAuthLoginURL
                        self?.codexAuthDeviceCode = update.deviceCode ?? self?.codexAuthDeviceCode
                        if update.deviceCode != nil { self?.codexAuthLoginMessage = "Enter the device code, then finish sign-in." }
                    }
                }
                let list = try await self.codexAuthCLI.list()
                if !trimmedName.isEmpty, let active = list.accounts.first(where: { $0.accountKey == list.activeAccountKey }) {
                    try await self.codexAuthCLI.setAlias(trimmedName, for: active.accountKey)
                }
                await self.loadCodexAccounts(afterMutation: true)
                self.codexAuthLoginMessage = nil
            } catch {
                self.codexAuthError = error.localizedDescription
                self.codexAuthLoginMessage = nil
            }
            self.codexAuthBusy = false
        }
    }

    func cancelCodexAuthLogin() {
        guard codexAuthBusy else { return }
        codexAuthLoginMessage = "Cancelling…"
        Task { await codexAuthCLI.cancelLogin() }
    }

    private func runCodexAuthMutation(_ operation: @escaping () async throws -> Void) {
        codexAuthBusy = true
        codexAuthError = nil
        Task { [weak self] in
            guard let self else { return }
            do {
                try await operation()
                await self.loadCodexAccounts(afterMutation: true)
            } catch {
                self.codexAuthError = error.localizedDescription
            }
            self.codexAuthBusy = false
        }
    }

    private func loadCodexAccounts(afterMutation: Bool, refreshUsage: Bool = false) async {
        let installed = await codexAuthCLI.isInstalled()
        codexAuthAvailable = installed
        guard installed else {
            codexAuthAccounts = []
            codexAuthError = "codex-auth not installed — npm i -g @loongphy/codex-auth"
            return
        }
        do {
            let list = try await codexAuthCLI.list(refreshUsage: refreshUsage)
            codexAuthAccounts = list.accounts
            codexAuthError = nil
            if afterMutation { await applyCodexAccountMutation() }
        } catch {
            codexAuthError = error.localizedDescription
        }
    }

    /// `switch`, `remove` and `login` rewrite auth.json. Reload it now and
    /// restart our app-server immediately when its startup account is stale.
    private func applyCodexAccountMutation() async {
        localCodexAccount = LocalCodexAccount.current()
        guard showCodex else { return }
        if usage.connectionStatus == .connected,
           let account = localCodexAccount,
           let started = serverManager.startedAccountId,
           account.accountId != started {
            usage = .notConnected
            await serverManager.restart()
        } else if usage.connectionStatus == .connected {
            fetchQuota()
        } else {
            connect()
        }
    }

    /// Continuous fallback polling (plan.md §7.3/§10): reconnect itself is handled
    /// by CodexServerManager's own backoff, this loop just re-fetches on a timer.
    private func startPollingLoop() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                try? await Task.sleep(for: .seconds(self.refreshIntervalSeconds))
                guard !Task.isCancelled else { return }
                if self.showCodex, self.usage.connectionStatus == .connected {
                    self.fetchQuota()
                }
                if self.showClaude {
                    self.fetchClaudeUsage()
                }
                if self.showAgy {
                    self.fetchAgy()
                }
                if self.showCodexServer {
                    self.fetchCodexServer()
                }
            }
        }
        // The status-line snapshot is a local file read, so follow it closely.
        claudeSnapshotTask?.cancel()
        claudeSnapshotTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                if self.showClaude { self.applyClaudeStatuslineSnapshot() }
            }
        }
    }

    /// Retried with backoff before surfacing an error: right after a boot-time
    /// launch (login item), `codex app-server` can accept the RPC connection before
    /// the network/its own auth session has finished settling — Wi-Fi alone can take
    /// 10-30s to come back after a restart — so the first `account/rateLimits/read`
    /// calls can fail transiently even though the process is otherwise healthy and a
    /// later call succeeds once the system has caught up.
    private static let fetchQuotaBackoffSteps: [Double] = [2, 4, 8, 15, 30]

    private func fetchQuota(attempt: Int = 0) {
        // The app-server keeps the login it started with: after an account switch its quota
        // would be the previous account's. Restart it; the `.connected` sink fetches again.
        let account = LocalCodexAccount.current()
        localCodexAccount = account
        if attempt == 0, let account, let started = serverManager.startedAccountId, account.accountId != started {
            Logger.log("Local Codex account changed (\(account.label)), restarting codex app-server")
            usage = .notConnected
            Task { await serverManager.restart() }
            return
        }
        Task {
            let service = UsagePollingService(rpcClient: serverManager.rpcClient)
            do {
                let response = try await service.fetchRateLimits()
                usage = .from(response, lastUpdated: Date(), connectionStatus: .connected)
            } catch {
                guard attempt < Self.fetchQuotaBackoffSteps.count else {
                    Logger.log("fetchQuota failed after retries: \(error)")
                    usage.connectionStatus = .error(error.localizedDescription)
                    return
                }
                let delay = Self.fetchQuotaBackoffSteps[attempt]
                Logger.log("fetchQuota failed (attempt \(attempt + 1)), retrying in \(delay)s: \(error)")
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                fetchQuota(attempt: attempt + 1)
            }
        }
    }

    /// Independent of the Codex process/RPC connection: this is a plain HTTPS
    /// call using Claude Code's own OAuth token, so it can succeed or fail on
    /// its own regardless of Codex's connection state.
    ///
    /// Two sources, merged (see `mergeClaude`):
    /// 1. Claude Code's status line (via `~/.claude/statusline-meter.sh`) writes
    ///    `rate_limits` to disk on every render. Free, but only as fresh as that
    ///    session's last API response, misses usage from other surfaces
    ///    (claude.ai, Cowork, other sessions) and an idle session can overwrite
    ///    it with older numbers.
    /// 2. /oauth/usage, the source of truth, rate-limited per token (shared with
    ///    the `claude` CLI): polled every `claudeApiInterval`, which starts at
    ///    30s, doubles on each 429 (up to 5 min, never below `retry-after`) and
    ///    drops back to 30s after a success.
    private static let claudeBaseInterval: TimeInterval = 30
    private static let claudeMaxInterval: TimeInterval = 300
    private var claudeApiInterval: TimeInterval = claudeBaseInterval
    /// Snapshots older than a 5-hour window can't say anything current.
    private static let claudeStatuslineMaxAge: TimeInterval = 5 * 3600
    private var claudeLastAttempt = Date.distantPast
    private var claudeRateLimitedUntil = Date.distantPast
    private var claudeApiState: UsageState?
    private var claudeSnapshotState: UsageState?
    private var claudeHasData: Bool { claudeApiState != nil || claudeSnapshotState != nil }

    private func applyClaudeStatuslineSnapshot() {
        guard let snapshot = claudeUsageService.readStatuslineSnapshot(maxAge: Self.claudeStatuslineMaxAge)
        else { return }
        // Several sessions share the file; an idle one can rewrite older numbers.
        claudeSnapshotState = claudeSnapshotState.map { Self.mergeClaude(api: $0, snapshot: snapshot) } ?? snapshot
        publishClaude()
    }

    private func publishClaude() {
        let merged = Self.mergeClaude(api: claudeApiState, snapshot: claudeSnapshotState)
        // Skip no-op assignments so the 2s snapshot loop doesn't redraw for nothing.
        if merged.primary?.usedPercent != claudeUsage.primary?.usedPercent
            || merged.secondary?.usedPercent != claudeUsage.secondary?.usedPercent
            || merged.primary?.resetsAt != claudeUsage.primary?.resetsAt
            || merged.secondary?.resetsAt != claudeUsage.secondary?.resetsAt
            || merged.lastUpdated != claudeUsage.lastUpdated
            || merged.connectionStatus != claudeUsage.connectionStatus {
            claudeUsage = merged
        }
    }

    /// Usage only grows inside a window, so per window: the later reset wins
    /// (a new window started), and for the same window the higher number wins
    /// (the other source just hasn't caught up yet).
    private static func mergeClaude(api: UsageState?, snapshot: UsageState?) -> UsageState {
        guard let api else { return snapshot ?? .notConnected }
        guard let snapshot else { return api }
        func pick(_ a: UsageWindow?, _ b: UsageWindow?) -> UsageWindow? {
            guard let a else { return b }
            guard let b else { return a }
            let ra = a.resetsAt ?? .distantPast, rb = b.resetsAt ?? .distantPast
            // API resets carry sub-second noise; the status line is whole seconds.
            if abs(ra.timeIntervalSince(rb)) > 60 { return ra > rb ? a : b }
            return a.usedPercent >= b.usedPercent ? a : b
        }
        let latest = max(api.lastUpdated ?? .distantPast, snapshot.lastUpdated ?? .distantPast)
        return UsageState(
            primary: pick(api.primary, snapshot.primary),
            secondary: pick(api.secondary, snapshot.secondary),
            lastUpdated: latest,
            connectionStatus: .connected
        )
    }

    /// `manual` (Refresh button) skips the min interval but never `retry-after`.
    private func fetchClaudeUsage(manual: Bool = false) {
        applyClaudeStatuslineSnapshot()
        let now = Date()
        guard now >= claudeRateLimitedUntil else { return }
        // Small slack so a 30s poll tick that lands a hair early still counts.
        guard manual || now.timeIntervalSince(claudeLastAttempt) >= claudeApiInterval - 1 else { return }
        claudeLastAttempt = now
        Task {
            do {
                let response = try await claudeUsageService.fetchUsage()
                claudeApiInterval = Self.claudeBaseInterval
                claudeApiState = .from(claude: response, lastUpdated: Date(), connectionStatus: .connected)
                publishClaude()
            } catch ClaudeUsageError.rateLimited(let retryAfter) {
                claudeApiInterval = min(claudeApiInterval * 2, Self.claudeMaxInterval)
                // With nothing on screen yet, retry as soon as the server allows.
                let floor: TimeInterval = claudeHasData ? claudeApiInterval : 15
                let wait = max(retryAfter ?? 60, floor) + 2
                if !claudeHasData {
                    Task { [weak self] in
                        try? await Task.sleep(for: .seconds(wait + 1))
                        self?.fetchClaudeUsage(manual: true)
                    }
                }
                let until = Date().addingTimeInterval(wait)
                claudeRateLimitedUntil = until
                Logger.log("Claude usage rate limited, next try in \(Int(wait))s")
                // Keep the last good numbers visible; only surface it when we have nothing.
                if !claudeHasData {
                    let clock = until.formatted(date: .omitted, time: .shortened)
                    claudeUsage.connectionStatus = .error("rate limited, retry at \(clock)")
                }
            } catch {
                Logger.log("fetchClaudeUsage failed: \(error)")
                if !claudeHasData {
                    claudeUsage.connectionStatus = .error(error.localizedDescription)
                }
            }
        }
    }

    /// Plain HTTPS/HTTP call to server-agy-api with the dashboard's read-only app token.
    /// The server caches quota for 30 s, so polling every 15-60 s costs Google nothing extra.
    private func fetchAgy() {
        guard let token = AgyTokenStore.read(),
              !agyBaseURL.trimmingCharacters(in: .whitespaces).isEmpty else {
            agy = AgyState(connectionStatus: .error(AgyStatusError.notConfigured.localizedDescription))
            return
        }
        let service = AgyStatusService(baseURL: agyBaseURL, token: token)
        Task {
            do {
                let status = try await service.fetchStatus()
                agy = .from(status, lastUpdated: Date())
            } catch {
                Logger.log("fetchAgy failed: \(error)")
                agy.connectionStatus = .error(error.localizedDescription)
            }
        }
    }

    /// Plain HTTPS/HTTP call to server-codex-api with the dashboard's read-only app token.
    /// This integration only reads `/dashboard/api/status`; it never calls switch or auto endpoints.
    private func fetchCodexServer() {
        guard let token = CodexServerTokenStore.read(),
              !codexServerBaseURL.trimmingCharacters(in: .whitespaces).isEmpty else {
            codexServer = CodexServerState(connectionStatus: .error(CodexServerStatusError.notConfigured.localizedDescription))
            return
        }
        let service = CodexServerStatusService(baseURL: codexServerBaseURL, token: token)
        Task {
            do {
                let status = try await service.fetchStatus()
                codexServer = .from(status, lastUpdated: Date())
            } catch {
                Logger.log("fetchCodexServer failed: \(error)")
                codexServer.connectionStatus = .error(error.localizedDescription)
            }
        }
    }
}
