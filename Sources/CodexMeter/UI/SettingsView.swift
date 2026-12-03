import SwiftUI

enum SettingsTab: Hashable { case general, display, data, codexAccounts, agy, codexServer }

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var appState: AppState
    @State private var selectedTab: SettingsTab
    @State private var agyTokenInput = ""
    @State private var agyTokenMessage = ""
    @State private var codexServerTokenInput = ""
    @State private var codexServerTokenMessage = ""
    @State private var addName = ""
    @State private var useDeviceCode = false
    @State private var renameAccount: CodexAuthAccount?
    @State private var renameText = ""
    @State private var removeAccount: CodexAuthAccount?

    init(settings: SettingsStore, appState: AppState, selectedTab: SettingsTab = .general) {
        self.settings = settings; self.appState = appState
        _selectedTab = State(initialValue: selectedTab)
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            generalTab.tabItem { Text("General") }.tag(SettingsTab.general)
            displayTab.tabItem { Text("Display") }.tag(SettingsTab.display)
            dataTab.tabItem { Text("Data") }.tag(SettingsTab.data)
            codexAccountsTab.tabItem { Text("Codex Accounts") }.tag(SettingsTab.codexAccounts)
            agyTab.tabItem { Text("Antigravity") }.tag(SettingsTab.agy)
            codexServerTab.tabItem { Text("Codex Server") }.tag(SettingsTab.codexServer)
        }
        .padding(20).frame(width: 620, height: 520)
        .onAppear { if selectedTab == .codexAccounts { appState.refreshCodexAccounts() } }
        .sheet(item: $renameAccount) { account in renameSheet(account) }
        .alert("Remove account?", isPresented: Binding(get: { removeAccount != nil }, set: { if !$0 { removeAccount = nil } })) {
            Button("Remove", role: .destructive) { if let removeAccount { appState.removeCodexAccount(removeAccount) }; removeAccount = nil }
            Button("Cancel", role: .cancel) { removeAccount = nil }
        } message: { if let account = removeAccount { Text(removeMessage(for: account)) } }
    }

    private var generalTab: some View { Form { Toggle("Launch at login", isOn: $settings.launchAtLogin) } }
    private var displayTab: some View {
        Form {
            Picker("Menu bar mode", selection: $settings.displayMode) { ForEach(DisplayMode.allCases) { Text($0.label).tag($0) } }.pickerStyle(.radioGroup)
            Toggle("Show Codex", isOn: $settings.showCodex); Toggle("Show Claude Code", isOn: $settings.showClaude)
            Toggle("Show Antigravity", isOn: $settings.showAgy); Toggle("Show Codex Server", isOn: $settings.showCodexServer)
        }
    }

    private var codexAccountsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Codex Accounts").font(.headline)
            Text("Codex CLI/App sessions already running keep the old account until restarted. Do not sign the same account into another machine or server: OpenAI rotates refresh tokens.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !appState.codexAuthAvailable {
                Text("codex-auth not installed — npm i -g @loongphy/codex-auth").foregroundStyle(.secondary)
                Spacer()
            } else {
                accountList; Divider(); addAccountArea
            }
            if let error = appState.codexAuthError { Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var accountList: some View {
        Group {
            if appState.codexAuthAccounts.isEmpty { Text("No saved Codex accounts.").foregroundStyle(.secondary) }
            else {
                List(appState.codexAuthAccounts) { account in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(account.name).fontWeight(.medium)
                                if account.active { Text("ACTIVE").font(.caption2).bold().padding(.horizontal, 5).padding(.vertical, 2).background(.green.opacity(0.16), in: Capsule()) }
                            }
                            Text(account.email ?? account.accountKey).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            HStack(spacing: 8) { if let plan = account.plan { Text(plan) }; if let usage = account.usageLabel { Text(usage) } }.font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        if !account.active {
                            Button("Switch") { appState.switchCodexAccount(account) }
                                .buttonStyle(.borderedProminent)
                                .disabled(appState.codexAuthBusy || appState.codexAuthRefreshing)
                        }
                        Menu {
                            Button("Rename") { renameText = account.alias ?? account.name; renameAccount = account }
                            Button("Remove", role: .destructive) { removeAccount = account }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .menuStyle(.borderlessButton)
                        .accessibilityLabel("More actions for \(account.name)")
                        .disabled(appState.codexAuthBusy)
                    }
                    .padding(.vertical, 5)
                    .listRowBackground(account.active ? Color.accentColor.opacity(0.10) : Color.clear)
                }.listStyle(.bordered).frame(minHeight: 170)
            }
        }
    }

    private var addAccountArea: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Add account").font(.headline)
            HStack {
                TextField("Name (optional)", text: $addName)
                Button("Sign in with ChatGPT") { appState.addCodexAccount(name: addName, deviceAuth: useDeviceCode); addName = "" }.disabled(appState.codexAuthBusy)
            }
            Toggle("Use device code", isOn: $useDeviceCode).font(.caption)
            if let code = appState.codexAuthDeviceCode { Text("Device code: \(code)").font(.caption).textSelection(.enabled) }
            if let url = appState.codexAuthLoginURL { Button("Open login page") { NSWorkspace.shared.open(url) } }
            if let message = appState.codexAuthLoginMessage { HStack { ProgressView().controlSize(.small); Text(message).font(.caption); Button("Cancel") { appState.cancelCodexAuthLogin() } } }
        }
    }

    private func renameSheet(_ account: CodexAuthAccount) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename \(account.name)").font(.headline); TextField("Name", text: $renameText)
            HStack {
                Button("Clear alias", role: .destructive) { appState.clearCodexAccountAlias(account); renameAccount = nil }
                Spacer(); Button("Cancel") { renameAccount = nil }
                Button("Save") { appState.renameCodexAccount(account, alias: renameText); renameAccount = nil }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 360)
    }

    private func removeMessage(for account: CodexAuthAccount) -> String {
        var message = "Remove \(account.name)? Its saved login is deleted from this Mac."
        if account.active {
            let replacement = appState.codexAuthAccounts.filter { $0.id != account.id }.max {
                let left = replacementScore($0), right = replacementScore($1)
                return left == right ? ($0.lastUsedAt ?? -1) < ($1.lastUsedAt ?? -1) : left < right
            }
            message += replacement.map { " \($0.name) will become active." } ?? " No saved account will remain active."
        }
        return message
    }
    private func replacementScore(_ account: CodexAuthAccount) -> Double {
        let now = Date().timeIntervalSince1970
        let windows = [account.usage?.primary, account.usage?.secondary].compactMap { $0 }
        let remaining = windows.map { window -> Double in
            if let reset = window.resetsAt, Double(reset) <= now { return 100 }
            return max(0, min(100, 100 - (window.usedPercent ?? 100)))
        }
        return remaining.min() ?? -1
    }

    private var agyTab: some View {
        Form {
            Toggle("Show Antigravity (server-agy-api)", isOn: $settings.showAgy)
            TextField("Server URL", text: $settings.agyBaseURL, prompt: Text("http://117.7.0.31:4082"))
            SecureField("App token", text: $agyTokenInput, prompt: Text(settings.hasAgyToken ? "saved in Keychain – paste to replace" : "paste token"))
            HStack {
                Button("Save token") { agyTokenMessage = settings.saveAgyToken(agyTokenInput) ? "Saved to Keychain" : "Could not save"; agyTokenInput = "" }.disabled(agyTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Remove") { settings.clearAgyToken(); agyTokenMessage = "Removed" }.disabled(!settings.hasAgyToken)
                Text(agyTokenMessage.isEmpty ? (settings.hasAgyToken ? "Token saved" : "No token") : agyTokenMessage).font(.caption).foregroundStyle(.secondary)
            }
            Picker("Menu bar badge", selection: $settings.agyBadgeGroup) { ForEach(AgyBadgeGroup.allCases) { Text($0.label).tag($0) } }
            Text("Token: open <server>/dashboard, sign in, click \"Token cho app\", Copy. Read-only: it cannot run prompts.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var codexServerTab: some View {
        Form {
            Toggle("Show Codex Server (server-codex-api)", isOn: $settings.showCodexServer)
            TextField("Server URL", text: $settings.codexServerBaseURL, prompt: Text("http://117.7.0.31:4083"))
            SecureField("App token", text: $codexServerTokenInput, prompt: Text(settings.hasCodexServerToken ? "saved in Keychain – paste to replace" : "paste token"))
            HStack {
                Button("Save token") { codexServerTokenMessage = settings.saveCodexServerToken(codexServerTokenInput) ? "Saved to Keychain" : "Could not save"; codexServerTokenInput = "" }.disabled(codexServerTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Remove") { settings.clearCodexServerToken(); codexServerTokenMessage = "Removed" }.disabled(!settings.hasCodexServerToken)
                Text(codexServerTokenMessage.isEmpty ? (settings.hasCodexServerToken ? "Token saved" : "No token") : codexServerTokenMessage).font(.caption).foregroundStyle(.secondary)
            }
            Text("Token: open <server>/dashboard, sign in, click \"Token cho app\", Copy. Read-only: it cannot run prompts.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var dataTab: some View { Form { Picker("Refresh interval", selection: $settings.refreshInterval) { ForEach(RefreshInterval.allCases) { Text($0.label).tag($0) } }.pickerStyle(.radioGroup) } }
}
