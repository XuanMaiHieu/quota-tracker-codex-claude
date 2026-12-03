import SwiftUI

struct PopupView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var settings: SettingsStore
    @State private var contentHeight: CGFloat = 400
    /// minY of the content inside the scroll area: 0 at the top, negative once scrolled.
    @State private var scrollOffset: CGFloat = 0
    @State private var accountsExpanded = false
    private static let fadeHeight: CGFloat = 28

    private var visibleHeight: CGFloat { min(max(contentHeight, 1), maxSectionsHeight) }  // never taller than the limit
    /// `contentHeight` is the sections' own height (measured before the bottom padding).
    private var scrollable: Bool { contentHeight > maxSectionsHeight }
    private var bottomPadding: CGFloat { scrollable ? Self.fadeHeight : 0 }
    private var hiddenAbove: Bool { scrollOffset < -2 }
    private var hiddenBelow: Bool { contentHeight + bottomPadding + scrollOffset > visibleHeight + 2 }

    /// Opaque in the middle; each edge fades to clear only while content is hidden past it.
    private var edgeFade: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [hiddenAbove ? .clear : .black, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: Self.fadeHeight)
            Color.black
            LinearGradient(colors: [.black, hiddenBelow ? .clear : .black], startPoint: .top, endPoint: .bottom)
                .frame(height: Self.fadeHeight)
        }
        .animation(.easeOut(duration: 0.15), value: hiddenAbove)
        .animation(.easeOut(duration: 0.15), value: hiddenBelow)
    }

    /// The whole popup stays within 70% of the screen height: past that the sections scroll
    /// between the fixed title and button row (~100 pt together with the padding).
    private var maxSectionsHeight: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 900
        return max(250, screen * 0.7 - 100)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Codex Meter")
                .font(.headline)

            // The scroll area is exactly as tall as its content (measured below), capped at the
            // limit: a bare ScrollView in a MenuBarExtra window collapses to a small height.
            // No scroll bar (it would take a gutter and misalign the rows); instead the top and
            // bottom edges fade out while there is more content hidden in that direction.
            ScrollView(.vertical) {
                sections
                    .background(
                        GeometryReader { proxy in
                            Color.clear
                                .preference(key: SectionsHeightKey.self, value: proxy.size.height)
                                .preference(key: SectionsOffsetKey.self, value: proxy.frame(in: .named("sections")).minY)
                        }
                    )
                    // Room after the last row so it can scroll fully out of the bottom fade.
                    .padding(.bottom, bottomPadding)
            }
            .coordinateSpace(name: "sections")
            .scrollIndicators(.never)
            .frame(height: visibleHeight)
            .mask(edgeFade)
            .onPreferenceChange(SectionsHeightKey.self) { contentHeight = $0 }
            .onPreferenceChange(SectionsOffsetKey.self) { scrollOffset = $0 }

            Divider()

            HStack {
                Button("Refresh") { appState.refresh() }
                Button("Settings") { SettingsWindowController.shared.show(settings: settings, appState: appState) }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 380)
        // Keep the menu-bar window translucent while providing a stable dark
        // surface for secondary labels over bright desktop backgrounds.
        .background(Color(red: 0.145, green: 0.192, blue: 0.243).opacity(0.85))
        .preferredColorScheme(.dark)
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 12) {
            if settings.showCodex {
                Divider()

                HStack {
                    AppLogo.image(named: "codex-logo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                    Text("Codex").font(.subheadline).bold()
                    Spacer()
                    StatusBadgeView(status: appState.usage.connectionStatus)
                }
                localCodexAccountPicker
                UsageRowView(title: "5-hour usage", window: appState.usage.primary, resetLabel: "Resets in")
                UsageRowView(title: "Weekly usage", window: appState.usage.secondary, resetLabel: "Resets on")
                if let lastUpdated = appState.usage.lastUpdated {
                    Text("Last updated \(lastUpdated.formatted(date: .omitted, time: .standard))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if settings.showClaude {
                Divider()

                HStack {
                    AppLogo.image(named: "claude-logo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                    Text("Claude Code").font(.subheadline).bold()
                    Spacer()
                    StatusBadgeView(status: appState.claudeUsage.connectionStatus)
                }
                UsageRowView(title: "5-hour usage", window: appState.claudeUsage.primary, resetLabel: "Resets in")
                UsageRowView(title: "7-day usage", window: appState.claudeUsage.secondary, resetLabel: "Resets on")
                if let lastUpdated = appState.claudeUsage.lastUpdated {
                    Text("Last updated \(lastUpdated.formatted(date: .omitted, time: .standard))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if settings.showAgy {
                Divider()

                HStack {
                    Image(systemName: "sparkles")
                        .foregroundStyle(MenuBarLabel.agyColor)
                        .frame(width: 18, height: 18)
                    Text("Antigravity").font(.subheadline).bold()
                    Spacer()
                    StatusBadgeView(status: appState.agy.connectionStatus)
                }
                AgyAccountsView(state: appState.agy)
                if let lastUpdated = appState.agy.lastUpdated {
                    Text("Last updated \(lastUpdated.formatted(date: .omitted, time: .standard))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if settings.showCodexServer {
                Divider()

                HStack {
                    Image(systemName: "server.rack")
                        .foregroundStyle(MenuBarLabel.codexServerColor)
                        .frame(width: 18, height: 18)
                    Text("Codex Server").font(.subheadline).bold()
                    Spacer()
                    StatusBadgeView(status: appState.codexServer.connectionStatus)
                }
                CodexServerAccountsView(state: appState.codexServer)
                if let lastUpdated = appState.codexServer.lastUpdated {
                    Text("Last updated \(lastUpdated.formatted(date: .omitted, time: .standard))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

        }
    }

    @ViewBuilder
    private var localCodexAccountPicker: some View {
        let accounts = appState.codexAuthAccounts
        if appState.codexAuthAvailable {
            let active = accounts.first(where: { $0.active })
            VStack(alignment: .leading, spacing: 7) {
                Button {
                    accountsExpanded.toggle()
                    if accountsExpanded { appState.refreshCodexAccountUsage() }
                } label: {
                    HStack(spacing: 6) {
                        Text(active?.name ?? appState.localCodexAccount?.label ?? "No active account")
                            .font(.caption).bold().lineLimit(1)
                        if active != nil {
                            Text("CURRENT")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.green)
                        }
                        Spacer(minLength: 4)
                        Text(accounts.count > 1 ? "Switch account" : "Manage account")
                            .font(.caption2).foregroundStyle(.secondary)
                        Image(systemName: accountsExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityLabel("Codex account: \(active?.name ?? "none"). Show accounts")

                if accountsExpanded {
                    if appState.codexAuthRefreshing {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Checking account quotas…")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(accounts) { account in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Text(account.name).font(.caption).bold().lineLimit(1)
                                        if account.active {
                                            Text("CURRENT")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.green)
                                        }
                                    }
                                    if let email = account.email, email != account.name {
                                        Text(email).font(.caption2).foregroundStyle(.secondary)
                                            .lineLimit(1).truncationMode(.middle)
                                    }
                                }
                                Spacer(minLength: 4)
                                if !account.active {
                                    Button("Switch") { appState.switchCodexAccount(account) }
                                        .controlSize(.small)
                                        .disabled(appState.codexAuthBusy || appState.codexAuthRefreshing)
                                }
                            }
                            HStack(spacing: 12) {
                                accountMeter("5H", percent: account.usage?.primary?.usedPercent)
                                accountMeter("W", percent: account.usage?.secondary?.usedPercent)
                            }
                            Text(accountUsageStatus(account))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(account.active ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if appState.codexAuthBusy {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Updating accounts…").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    if let error = appState.codexAuthError {
                        Text(error).font(.caption2).foregroundStyle(.red)
                    }
                    Button("Manage accounts…") {
                        SettingsWindowController.shared.show(settings: settings, appState: appState, tab: .codexAccounts)
                    }
                    .font(.caption)
                }
            }
        } else if let error = appState.codexAuthError {
            Text(error).font(.caption).foregroundStyle(.secondary)
        } else if let account = appState.localCodexAccount {
            Text(account.label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func accountMeter(_ label: String, percent: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(label) \(percent.map { "\(Int($0.rounded()))%" } ?? "—")")
                .font(.caption2.monospacedDigit())
            ProgressView(value: percent ?? 0, total: 100)
                .tint(UsageColor.forPercent(percent))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func accountUsageStatus(_ account: CodexAuthAccount) -> String {
        guard let usage = account.usage, let timestamp = usage.updatedAt else { return "No quota recorded" }
        let time = Date(timeIntervalSince1970: TimeInterval(timestamp))
            .formatted(date: .abbreviated, time: .shortened)
        return usage.source == "api" && usage.refresh?.status == "ok"
            ? "Live · updated \(time)" : "Last known · \(time)"
    }
}

private struct SectionsHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct SectionsOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
