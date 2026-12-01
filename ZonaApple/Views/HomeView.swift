import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var dataManager: GameDataManager
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Binding var selectedTab: LauncherTab

    private var compact: Bool { horizontalSizeClass == .compact }

    var body: some View {
        ScrollView {
            Group {
                if compact {
                    VStack(spacing: 14) {
                        heroPanel
                        statusPanel
                    }
                } else {
                    HStack(alignment: .top, spacing: 18) {
                        heroPanel.frame(maxWidth: .infinity)
                        statusPanel.frame(width: 310)
                    }
                }
            }
            .padding(compact ? 12 : 22)
        }
    }

    private var heroPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: compact ? 12 : 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("ENTER THE CITY")
                            .font(.caption.weight(.black))
                            .foregroundStyle(ZonaAppleTheme.accent)
                        Text(appState.featuredServer?.displayName ?? "Real Life Roleplay")
                            .font(.system(size: compact ? 24 : 31, weight: .black, design: .rounded))
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)
                        Text(appState.featuredServer?.displayMode ?? "Roleplay • San Andreas")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let server = appState.featuredServer {
                        StatusPill(online: server.online, text: server.online ? "ONLINE" : "OFFLINE")
                    }
                }

                HStack(spacing: 10) {
                    metric(icon: "person.2.fill", value: playerCount, label: "players")
                    metric(icon: "network", value: pingValue, label: "ping")
                    metric(icon: "map.fill", value: appState.featuredServer?.mapname ?? "San Andreas", label: "map")
                }

                VStack(alignment: .leading, spacing: 7) {
                    Text("YOUR NICKNAME")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(.secondary)
                    TextField("First_Last", text: $settings.nickname)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.14)))
                }

                ZonaApplePrimaryButton(
                    title: "PLAY NOW",
                    systemImage: "play.fill",
                    disabled: appState.featuredServer == nil
                ) {
                    if let server = appState.featuredServer {
                        Task { await appState.launch(server) }
                    }
                }

                Text("Server: \(appState.featuredServer?.ip ?? SettingsStore.defaultServerHost):\(appState.featuredServer?.port ?? SettingsStore.defaultServerPort) • API: \(settings.apiBaseURL)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusPanel: some View {
        VStack(spacing: 14) {
            GlassPanel {
                VStack(alignment: .leading, spacing: 10) {
                    Label("GAME DATA", systemImage: "internaldrive.fill")
                        .font(.headline.bold())
                    Text(dataManager.hasLocalData ? "Files ready" : "Files required")
                        .font(.title3.weight(.black))
                    Text("\(dataManager.localFileCount) files • \(ZonaAppleFormatters.bytes.string(fromByteCount: dataManager.localBytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ProgressView(value: dataManager.progress).tint(ZonaAppleTheme.accent)
                    if let revision = dataManager.installedRevision {
                        Text("rev. \(revision.prefix(12))")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Button("Manage files") { selectedTab = .files }
                        .font(.subheadline.bold())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GlassPanel {
                VStack(alignment: .leading, spacing: 9) {
                    Text("SYSTEM")
                        .font(.caption.weight(.black))
                        .foregroundStyle(ZonaAppleTheme.violet)
                    statusLine("Launcher", value: "v\(appState.currentVersion)")
                    statusLine("Runtime", value: appState.runtimeStatusText)
                    if let minimum = appState.clientConfig?.ios?.minimumIOS {
                        statusLine("Minimum iOS", value: minimum)
                    }
                    if appState.updateAvailable,
                       appState.clientConfig?.ios?.preferredDistributionURL != nil {
                        Button("Update Real Life Roleplay") { appState.openDistributionPage() }
                            .font(.subheadline.bold())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GlassPanel {
                VStack(alignment: .leading, spacing: 10) {
                    Text("COMMUNITY")
                        .font(.caption.weight(.black))
                        .foregroundStyle(ZonaAppleTheme.blue)
                    linkButton("Discord", icon: "bubble.left.and.bubble.right.fill", url: appState.clientConfig?.discordURL)
                    linkButton("WhatsApp", icon: "message.fill", url: appState.clientConfig?.whatsappURL)
                    linkButton("Website", icon: "globe", url: appState.clientConfig?.siteURL)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var playerCount: String {
        guard let server = appState.featuredServer else { return "--/--" }
        return "\(server.players)/\(server.maxplayers)"
    }

    private var pingValue: String {
        guard let server = appState.featuredServer, server.ping > 0 else { return "-- ms" }
        return "\(server.ping) ms"
    }

    private func metric(icon: String, value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).foregroundStyle(ZonaAppleTheme.accent)
            Text(value).font(.subheadline.weight(.black)).lineLimit(1).minimumScaleFactor(0.65)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private func statusLine(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.weight(.bold)).lineLimit(2)
        }
    }

    private func linkButton(_ title: String, icon: String, url: String?) -> some View {
        Button {
            if let url, let target = URL(string: url) { openURL(target) }
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .disabled(url?.isEmpty != false)
    }
}
