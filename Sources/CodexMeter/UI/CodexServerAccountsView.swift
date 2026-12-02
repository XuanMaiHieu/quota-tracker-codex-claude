import SwiftUI

/// Popup section body for server-codex-api: the live account is listed first with both usage windows.
struct CodexServerAccountsView: View {
    let state: CodexServerState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Text("Auto-switch \(state.autoSwitch ? "on" : "off")")
                if state.isSwitching {
                    Text("switching…")
                        .foregroundStyle(.orange)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if state.isBlocked {
                let until = state.blockedUntil.map(CountdownFormatter.resetsOn) ?? "an unknown time"
                Label("All accounts out until \(until)",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if let error = state.accountsError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            if let error = state.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            ForEach(state.accounts) { account in
                CodexServerAccountBlock(account: account)
            }
            if state.lastUpdated != nil {
                Text("Queue \(state.running)/\(state.maxConcurrency) running · \(state.queued) waiting · \(state.switches) account switches")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// One compact block per account: name + badges + email on one line, one 5H / W meter row,
/// one reset line (same density as the Antigravity section).
private struct CodexServerAccountBlock: View {
    let account: CodexServerAccount

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(account.name).font(.subheadline).bold()
                if account.isActive { badge("LIVE", color: .green) }
                if account.isExhausted { badge("OUT", color: .red) }
                Spacer()
                Text(detailText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if account.refreshStatus != "ok" {
                Text("quota unavailable (\(account.refreshStatus))")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack(spacing: 6) {
                MiniMeter(label: "5H", window: account.fiveHour)
                MiniMeter(label: "W", window: account.weekly)
            }
            if let resets = resetText {
                Text(resets)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var detailText: String {
        let email = account.email.flatMap { $0 == account.name ? nil : $0 }
        return [account.plan, email].compactMap { $0 }.joined(separator: " · ")
    }

    private var resetText: String? {
        var parts: [String] = []
        if let five = account.fiveHour, five.resetsAt != nil {
            parts.append("5H \(CountdownFormatter.resetsIn(five.resetsAt)) (\(CountdownFormatter.resetsAtClockTime(five.resetsAt)))")
        }
        if let weekly = account.weekly, weekly.resetsAt != nil {
            parts.append("W \(CountdownFormatter.resetsOn(weekly.resetsAt))")
        }
        return parts.isEmpty ? nil : "resets " + parts.joined(separator: " · ")
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color, in: Capsule())
    }
}
