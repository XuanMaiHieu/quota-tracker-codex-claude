import Foundation

// MARK: - Wire types (verified against the real Claude Code `oauth/usage` endpoint)

struct ClaudeUsageWindowWire: Decodable {
    let utilization: Double?
    let resetsAt: String?

    enum CodingKeys: String, CodingKey {
        case utilization
        case resetsAt = "resets_at"
    }
}

struct ClaudeUsageResponseWire: Decodable {
    let fiveHour: ClaudeUsageWindowWire?
    let sevenDay: ClaudeUsageWindowWire?

    enum CodingKeys: String, CodingKey {
        case fiveHour = "five_hour"
        case sevenDay = "seven_day"
    }
}

// MARK: - Normalization into the shared UsageWindow/UsageState UI types

private let claudeISOFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()

extension UsageWindow {
    init?(claudeWire wire: ClaudeUsageWindowWire, kind: UsageWindowKind) {
        guard let utilization = wire.utilization else { return nil }
        self.kind = kind
        usedPercent = utilization
        resetsAt = wire.resetsAt.flatMap { claudeISOFormatter.date(from: $0) }
        durationMinutes = nil
    }
}

extension UsageState {
    static func from(claude wire: ClaudeUsageResponseWire, lastUpdated: Date, connectionStatus: ConnectionStatus) -> UsageState {
        UsageState(
            primary: wire.fiveHour.flatMap { UsageWindow(claudeWire: $0, kind: .fiveHour) },
            secondary: wire.sevenDay.flatMap { UsageWindow(claudeWire: $0, kind: .weekly) },
            lastUpdated: lastUpdated,
            connectionStatus: connectionStatus
        )
    }
}

// MARK: - Claude Code status-line snapshot

/// `rate_limits` from the JSON Claude Code feeds its status-line command,
/// saved to disk by `~/.claude/statusline-meter.sh`. Claude Code refreshes it
/// from the headers of its own API responses, so reading it costs no request.
struct ClaudeStatuslineWire: Decodable {
    struct Window: Decodable {
        let usedPercentage: Double?
        let resetsAt: Double?

        enum CodingKeys: String, CodingKey {
            case usedPercentage = "used_percentage"
            case resetsAt = "resets_at"
        }
    }

    struct RateLimits: Decodable {
        let fiveHour: Window?
        let sevenDay: Window?

        enum CodingKeys: String, CodingKey {
            case fiveHour = "five_hour"
            case sevenDay = "seven_day"
        }
    }

    let rateLimits: RateLimits?

    enum CodingKeys: String, CodingKey {
        case rateLimits = "rate_limits"
    }
}

extension UsageWindow {
    init?(statusline wire: ClaudeStatuslineWire.Window, kind: UsageWindowKind) {
        guard let used = wire.usedPercentage else { return nil }
        self.kind = kind
        usedPercent = used
        resetsAt = wire.resetsAt.map { Date(timeIntervalSince1970: $0) }
        durationMinutes = nil
    }
}

extension UsageState {
    static func from(statusline limits: ClaudeStatuslineWire.RateLimits, lastUpdated: Date) -> UsageState {
        UsageState(
            primary: limits.fiveHour.flatMap { UsageWindow(statusline: $0, kind: .fiveHour) },
            secondary: limits.sevenDay.flatMap { UsageWindow(statusline: $0, kind: .weekly) },
            lastUpdated: lastUpdated,
            connectionStatus: .connected
        )
    }
}
