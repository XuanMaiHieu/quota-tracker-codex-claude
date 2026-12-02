import Foundation
import ServiceManagement

@MainActor
final class SettingsStore: ObservableObject {
    @Published var displayMode: DisplayMode {
        didSet { defaults.set(displayMode.rawValue, forKey: Keys.displayMode) }
    }
    @Published var refreshInterval: RefreshInterval {
        didSet { defaults.set(refreshInterval.rawValue, forKey: Keys.refreshInterval) }
    }
    @Published var showCodex: Bool {
        didSet { defaults.set(showCodex, forKey: Keys.showCodex) }
    }
    @Published var showClaude: Bool {
        didSet { defaults.set(showClaude, forKey: Keys.showClaude) }
    }
    @Published var showAgy: Bool {
        didSet { defaults.set(showAgy, forKey: Keys.showAgy) }
    }
    @Published var showCodexServer: Bool {
        didSet { defaults.set(showCodexServer, forKey: Keys.showCodexServer) }
    }
    /// server-agy-api base URL, e.g. http://117.7.0.31:4082 (the token lives in the Keychain).
    @Published var agyBaseURL: String {
        didSet { defaults.set(agyBaseURL, forKey: Keys.agyBaseURL) }
    }
    /// server-codex-api base URL (the token lives in the Keychain).
    @Published var codexServerBaseURL: String {
        didSet { defaults.set(codexServerBaseURL, forKey: Keys.codexServerBaseURL) }
    }
    @Published var agyBadgeGroup: AgyBadgeGroup {
        didSet { defaults.set(agyBadgeGroup.rawValue, forKey: Keys.agyBadgeGroup) }
    }
    @Published private(set) var hasAgyToken: Bool
    /// Bumped whenever the token is saved or removed, so AppState refetches.
    @Published private(set) var agyTokenRevision = 0
    @Published private(set) var hasCodexServerToken: Bool
    /// Bumped whenever the Codex Server token is saved or removed, so AppState refetches.
    @Published private(set) var codexServerTokenRevision = 0
    /// Source of truth is `SMAppService.mainApp.status`, not the stored default,
    /// since the user can revoke login items from System Settings directly.
    @Published var launchAtLogin: Bool {
        didSet { applyLaunchAtLogin(launchAtLogin) }
    }

    private let defaults: UserDefaults

    private enum Keys {
        static let displayMode = "displayMode"
        static let refreshInterval = "refreshInterval"
        static let didBootstrapLaunchAtLogin = "didBootstrapLaunchAtLogin"
        static let showCodex = "showCodex"
        static let showClaude = "showClaude"
        static let showAgy = "showAgy"
        static let showCodexServer = "showCodexServer"
        static let agyBaseURL = "agyBaseURL"
        static let codexServerBaseURL = "codexServerBaseURL"
        static let agyBadgeGroup = "agyBadgeGroup"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        displayMode = DisplayMode(rawValue: defaults.string(forKey: Keys.displayMode) ?? "") ?? .useful
        refreshInterval = RefreshInterval(rawValue: defaults.integer(forKey: Keys.refreshInterval)) ?? .thirty
        // Default to true when unset (absence of the key, not `false`, means "never configured").
        showCodex = (defaults.object(forKey: Keys.showCodex) as? Bool) ?? true
        showClaude = (defaults.object(forKey: Keys.showClaude) as? Bool) ?? true
        showAgy = (defaults.object(forKey: Keys.showAgy) as? Bool) ?? true
        showCodexServer = (defaults.object(forKey: Keys.showCodexServer) as? Bool) ?? true
        agyBaseURL = defaults.string(forKey: Keys.agyBaseURL) ?? "http://117.7.0.31:4082"
        codexServerBaseURL = defaults.string(forKey: Keys.codexServerBaseURL) ?? "http://117.7.0.31:4083"
        agyBadgeGroup = AgyBadgeGroup(rawValue: defaults.string(forKey: Keys.agyBadgeGroup) ?? "") ?? .mostUsed
        hasAgyToken = AgyTokenStore.read() != nil
        hasCodexServerToken = CodexServerTokenStore.read() != nil
        launchAtLogin = SMAppService.mainApp.status == .enabled

        // First run ever: enable "launch at login" automatically so a fresh
        // install starts working on boot without an extra manual step.
        if !defaults.bool(forKey: Keys.didBootstrapLaunchAtLogin) {
            defaults.set(true, forKey: Keys.didBootstrapLaunchAtLogin)
            if !launchAtLogin {
                launchAtLogin = true // triggers didSet -> applyLaunchAtLogin, self is fully initialized by now
            }
        }
    }

    @discardableResult
    func saveAgyToken(_ token: String) -> Bool {
        let ok = AgyTokenStore.save(token)
        hasAgyToken = AgyTokenStore.read() != nil
        agyTokenRevision += 1
        return ok
    }

    func clearAgyToken() {
        AgyTokenStore.delete()
        hasAgyToken = AgyTokenStore.read() != nil
        agyTokenRevision += 1
    }

    @discardableResult
    func saveCodexServerToken(_ token: String) -> Bool {
        let ok = CodexServerTokenStore.save(token)
        hasCodexServerToken = CodexServerTokenStore.read() != nil
        codexServerTokenRevision += 1
        return ok
    }

    func clearCodexServerToken() {
        CodexServerTokenStore.delete()
        hasCodexServerToken = CodexServerTokenStore.read() != nil
        codexServerTokenRevision += 1
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            let isRegistered = SMAppService.mainApp.status == .enabled
            if enabled && !isRegistered {
                try SMAppService.mainApp.register()
            } else if !enabled && isRegistered {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Logger.log("SMAppService toggle failed: \(error.localizedDescription)")
        }
    }
}
