import Foundation

// MARK: - Wire types (server-codex-api `GET /dashboard/api/status`, read-only app token)

struct CodexServerUsageWire: Decodable {
    let usedPercent: Double?
    let resetsAt: Double?

    enum CodingKeys: String, CodingKey {
        case usedPercent = "used_percent"
        case resetsAt = "resets_at"
    }
}

struct CodexServerAccountWire: Decodable {
    let accountKey: String?
    let email: String?
    let alias: String?
    let plan: String?
    let active: Bool?
    let exhausted: Bool?
    let fiveHour: CodexServerUsageWire?
    let weekly: CodexServerUsageWire?
    let refreshStatus: String?
    let updatedAt: Double?

    enum CodingKeys: String, CodingKey {
        case email, alias, plan, active, exhausted
        case accountKey = "account_key"
        case fiveHour = "five_hour"
        case weekly
        case refreshStatus = "refresh_status"
        case updatedAt = "updated_at"
    }
}

struct CodexServerBlockedWire: Decodable {
    let resetAt: Double?
    let retryAfter: Double?

    enum CodingKeys: String, CodingKey {
        case resetAt = "reset_at"
        case retryAfter = "retry_after"
    }
}

struct CodexServerStateWire: Decodable {
    let enabled: Bool?
    let auto: Bool?
    let account: String?
    let accountKey: String?
    let generation: Int?
    let switches: Int?
    let switching: Bool?
    let blocked: CodexServerBlockedWire?
    let lastError: String?

    enum CodingKeys: String, CodingKey {
        case enabled, auto, account, generation, switches, switching, blocked
        case accountKey = "account_key"
        case lastError = "last_error"
    }
}

struct CodexServerQueueWire: Decodable {
    let running: Int?
    let queued: Int?
    let maxConcurrency: Int?
}

struct CodexServerStatusWire: Decodable {
    let state: CodexServerStateWire
    let queue: CodexServerQueueWire
    let accounts: [CodexServerAccountWire]?
    let accountsError: String?

    enum CodingKeys: String, CodingKey {
        case state, queue, accounts
        case accountsError = "accounts_error"
    }
}

// MARK: - UI-facing types

struct CodexServerAccount: Identifiable {
    let id: String
    let name: String
    let email: String?
    let plan: String?
    let isActive: Bool
    let isExhausted: Bool
    let fiveHour: UsageWindow?
    let weekly: UsageWindow?
    let refreshStatus: String
}

struct CodexServerState {
    var accounts: [CodexServerAccount] = []
    var enabled = false
    var autoSwitch = false
    var activeName: String?
    var activeAccountKey: String?
    var switches = 0
    var isSwitching = false
    var isBlocked = false
    var blockedUntil: Date?
    var running = 0
    var queued = 0
    var maxConcurrency = 0
    var accountsError: String?
    var lastError: String?
    var lastUpdated: Date?
    var connectionStatus: ConnectionStatus = .connecting

    var activeAccount: CodexServerAccount? {
        accounts.first { $0.isActive }
            ?? accounts.first { $0.id == activeAccountKey || $0.name == activeName }
    }
}

// MARK: - Normalization (server reports already-used percentages)

extension UsageWindow {
    init?(codexServer wire: CodexServerUsageWire?, kind: UsageWindowKind) {
        guard let wire, let usedPercent = wire.usedPercent else { return nil }
        self.kind = kind
        self.usedPercent = max(0, min(100, usedPercent))
        resetsAt = wire.resetsAt.map { Date(timeIntervalSince1970: $0) }
        durationMinutes = nil
    }
}

extension CodexServerState {
    static func from(_ wire: CodexServerStatusWire, lastUpdated: Date) -> CodexServerState {
        let accounts = (wire.accounts ?? [])
            .enumerated()
            .map { index, account in
                let id = account.accountKey ?? account.alias ?? account.email ?? "account-\(index)"
                return CodexServerAccount(
                    id: id,
                    name: account.alias ?? account.email ?? id,
                    email: account.email,
                    plan: account.plan,
                    isActive: account.active ?? false,
                    isExhausted: account.exhausted ?? false,
                    fiveHour: UsageWindow(codexServer: account.fiveHour, kind: .fiveHour),
                    weekly: UsageWindow(codexServer: account.weekly, kind: .weekly),
                    refreshStatus: account.refreshStatus ?? "no_data"
                )
            }
            .sorted { ($0.isActive ? 0 : 1, $0.name) < ($1.isActive ? 0 : 1, $1.name) }
        let blockedUntil = wire.state.blocked?.resetAt.map { Date(timeIntervalSince1970: $0) }
            ?? wire.state.blocked?.retryAfter.map { lastUpdated.addingTimeInterval($0) }
        return CodexServerState(
            accounts: accounts,
            enabled: wire.state.enabled ?? false,
            autoSwitch: wire.state.auto ?? false,
            activeName: wire.state.account,
            activeAccountKey: wire.state.accountKey,
            switches: wire.state.switches ?? 0,
            isSwitching: wire.state.switching ?? false,
            isBlocked: wire.state.blocked != nil,
            blockedUntil: blockedUntil,
            running: wire.queue.running ?? 0,
            queued: wire.queue.queued ?? 0,
            maxConcurrency: wire.queue.maxConcurrency ?? 0,
            accountsError: wire.accountsError,
            lastError: wire.state.lastError,
            lastUpdated: lastUpdated,
            connectionStatus: .connected
        )
    }
}
