import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var appState: AppState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showsReset = false

    private var compact: Bool { horizontalSizeClass == .compact }

    var body: some View {
        ScrollView {
            Group {
                if compact {
                    VStack(spacing: 14) { connectionPanel; runtimePanel }
                } else {
                    HStack(alignment: .top, spacing: 18) {
                        connectionPanel.frame(maxWidth: .infinity)
                        runtimePanel.frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(compact ? 12 : 22)
        }
        .confirmationDialog("Reset all settings to defaults?", isPresented: $showsReset) {
            Button("Reset", role: .destructive) { settings.restoreDefaults() }
            Button("Cancel", role: .cancel) { }
        }
    }

    private var connectionPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 14) {
                Text("CONNECTION")
                    .font(.caption.weight(.black))
                    .foregroundStyle(ZonaAppleTheme.accent)
                field("Nickname", text: $settings.nickname, prompt: "First_Last")
                field("API Base URL", text: $settings.apiBaseURL, prompt: "http://192.168.100.210:3332")
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                Button {
                    Task { await appState.refresh() }
                } label: {
                    Label("Test & Refresh API", systemImage: "network")
                        .font(.headline.bold())
                }
                if let last = appState.lastRefresh {
                    Text("Last refreshed: \(ZonaAppleFormatters.date.string(from: last))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var runtimePanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 14) {
                Text("GAME RUNTIME")
                    .font(.caption.weight(.black))
                    .foregroundStyle(ZonaAppleTheme.violet)
                Text(appState.runtimeStatusText)
                    .font(.headline)
                field("External URL Scheme", text: $settings.gameURLScheme, prompt: "reallifegame://connect")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle("Require game data before playing", isOn: $settings.requiresGameData)
                Toggle("Launcher music", isOn: $settings.musicEnabled)
                Text("Real Life Roleplay first checks for an embedded ARM64 runtime, then falls back to the configured external URL scheme.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let message = appState.clientConfig?.ios?.message, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(ZonaAppleTheme.warning)
                }
                Button(role: .destructive) { showsReset = true } label: {
                    Label("Reset settings", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }

    private func field(_ title: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            TextField(prompt, text: text)
                .padding(12)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(.white.opacity(0.13)))
        }
    }
}
