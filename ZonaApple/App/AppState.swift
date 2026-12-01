import Foundation
import UIKit
import Combine

@MainActor
final class AppState: ObservableObject {
    @Published var clientConfig: ClientConfigEnvelope?
    @Published var servers: [GameServer] = []
    @Published var news: [NewsItem] = []
    @Published var isRefreshing = false
    @Published var lastRefresh: Date?
    @Published var errorMessage: String?
    @Published var runtimeMessage = ""
    @Published var showsRuntimeAlert = false

    let settings: SettingsStore
    let dataManager: GameDataManager

    init(settings: SettingsStore, dataManager: GameDataManager) {
        self.settings = settings
        self.dataManager = dataManager
    }

    var featuredServer: GameServer? {
        servers.first(where: { $0.featured == true }) ?? servers.first
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    var minimumIOSMessage: String? {
        guard let minimum = clientConfig?.ios?.minimumIOS, !minimum.isEmpty else { return nil }
        let current = UIDevice.current.systemVersion
        if compareVersion(current, minimum) == .orderedAscending {
            return "This version of Real Life Roleplay requires iOS \(minimum) or later. This device is running iOS \(current)."
        }
        return nil
    }

    var updateAvailable: Bool {
        guard let ios = clientConfig?.ios else { return false }
        let localBuild = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
        if let remoteBuild = ios.versionCode, remoteBuild > 0, localBuild > 0 {
            return localBuild < remoteBuild
        }
        guard let remote = ios.versionName, !remote.isEmpty else { return false }
        return compareVersion(currentVersion, remote) == .orderedAscending
    }

    var runtimeStatusText: String {
        let bridge = RuntimeBridgeCoordinator(externalScheme: settings.gameURLScheme)
        if bridge.hasEmbeddedRuntime { return "Embedded iOS runtime active" }
        if bridge.hasExternalRuntime { return "External iOS runtime installed" }
        if clientConfig?.ios?.gameplayBridgeReady == true { return "Full iOS gameplay ready" }
        if clientConfig?.ios?.remotePedBridgeReady == true && clientConfig?.ios?.onFootSyncReady == true {
            return "Remote peds + on-foot + chat/dialogs ready"
        }
        if clientConfig?.ios?.gtaHostRuntimeReady == true && clientConfig?.ios?.sampTransportReady == true {
            return "GTA-host + SA-MP active; vehicles/objects in progress"
        }
        if clientConfig?.ios?.runtimeAvailable == true { return "iOS runtime advertised by API" }
        return "iOS runtime not embedded"
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        errorMessage = nil
        defer { isRefreshing = false }

        do {
            let api = try APIClient(baseURLString: settings.apiBaseURL)
            var failures: [String] = []

            do {
                clientConfig = try await api.fetchClientConfig()
            } catch {
                failures.append("config: \(error.localizedDescription)")
            }

            do {
                let envelope = try await api.fetchHostedServers()
                servers = envelope.servers.isEmpty ? [.zonaAppleFallback] : envelope.servers
            } catch {
                servers = [.zonaAppleFallback]
                failures.append("servers: \(error.localizedDescription)")
            }

            do {
                news = (try await api.fetchNews()).items
            } catch {
                failures.append("news: \(error.localizedDescription)")
            }

            if servers.isEmpty { servers = [.zonaAppleFallback] }
            lastRefresh = Date()
            errorMessage = failures.isEmpty ? nil : "Some services did not respond (\(failures.joined(separator: "; "))). The default server is still available."
        } catch {
            servers = [.zonaAppleFallback]
            errorMessage = error.localizedDescription
        }
    }

    func launch(_ server: GameServer) async {
        let nickname = settings.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidNickname(nickname) else {
            presentRuntimeMessage("Use a nickname between 3 and 24 characters with only letters, numbers, and underscore.")
            return
        }

        if let minimumIOSMessage {
            presentRuntimeMessage(minimumIOSMessage)
            return
        }

        if settings.requiresGameData && !dataManager.hasLocalData {
            presentRuntimeMessage("Game data has not been imported or synced yet. Open Files and sync game data before playing.")
            return
        }

        do {
            let bridge = RuntimeBridgeCoordinator(externalScheme: settings.gameURLScheme)
            let result = try await bridge.launch(
                server: server,
                nickname: nickname,
                dataDirectory: dataManager.rootDirectory,
                apiBaseURL: settings.apiBaseURL
            )
            switch result {
            case .embedded, .external:
                break
            case .unavailable:
                presentRuntimeMessage(
                    "This target is the companion launcher. For the playable build, install the GTA-host IPA built with Scripts/build_gta_host_ipa.sh and your GTA SA iOS copy."
                )
            case .failed:
                presentRuntimeMessage("The iOS runtime was found, but could not start the game.")
            }
        } catch {
            presentRuntimeMessage(error.localizedDescription)
        }
    }

    func openDistributionPage() {
        guard let value = clientConfig?.ios?.preferredDistributionURL,
              let url = URL(string: value) else { return }
        UIApplication.shared.open(url)
    }

    private func isValidNickname(_ nickname: String) -> Bool {
        guard (3...24).contains(nickname.count) else { return false }
        return nickname.range(of: "^[A-Za-z0-9_]+$", options: .regularExpression) != nil
    }

    private func compareVersion(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(rhs, options: .numeric)
    }

    private func presentRuntimeMessage(_ message: String) {
        runtimeMessage = message
        showsRuntimeAlert = true
    }
}
