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

private struct CodexServerAccountBlock: View {
    let account: CodexServerAccount

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(account.name).font(.subheadline).bold()
                if account.isActive { badge("LIVE", color: .green) }
                if account.isExhausted { badge("EXHAUSTED", color: .red) }
                Spacer()
                if let plan = account.plan {
                    Text(plan).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let email = account.email, email != account.name {
                Text(email)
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
            UsageRowView(title: "5-hour usage", window: account.fiveHour, resetLabel: "Resets in")
            UsageRowView(title: "Weekly usage", window: account.weekly, resetLabel: "Resets on")
        }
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
