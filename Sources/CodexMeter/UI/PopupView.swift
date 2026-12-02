import SwiftUI

struct PopupView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var settings: SettingsStore
    @State private var contentHeight: CGFloat = 400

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
            ScrollView(.vertical) {
                sections
                    .padding(.trailing, contentHeight > maxSectionsHeight ? 8 : 0)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: SectionsHeightKey.self, value: proxy.size.height)
                        }
                    )
            }
            .frame(height: min(max(contentHeight, 1), maxSectionsHeight))
            .onPreferenceChange(SectionsHeightKey.self) { contentHeight = $0 }

            Divider()

            HStack {
                Button("Refresh") { appState.refresh() }
                Button("Settings") { SettingsWindowController.shared.show(settings: settings) }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 380)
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
                if let account = appState.localCodexAccount {
                    Text(account.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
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
}

private struct SectionsHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
