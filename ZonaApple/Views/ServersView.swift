import SwiftUI

struct ServersView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            if appState.servers.isEmpty {
                EmptyState(icon: "server.rack", title: "No servers loaded", message: appState.errorMessage ?? "Refresh the API to load servers.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 13) {
                        ForEach(appState.servers) { server in
                            GlassPanel {
                                HStack(spacing: 14) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text(server.displayName).font(.title3.weight(.black)).lineLimit(1)
                                            if server.featured == true {
                                                Text("FEATURED")
                                                    .font(.caption2.weight(.black))
                                                    .foregroundStyle(.black)
                                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                                    .background(ZonaAppleTheme.accent, in: Capsule())
                                            }
                                        }
                                        Text("\(server.ip):\(server.port) • \(server.displayMode)")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    Spacer(minLength: 6)
                                    VStack(alignment: .trailing, spacing: 5) {
                                        StatusPill(online: server.online, text: server.online ? "\(server.players)/\(server.maxplayers)" : "offline")
                                        Text(server.ping > 0 ? "\(server.ping) ms" : "no response")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Button {
                                        Task { await appState.launch(server) }
                                    } label: {
                                        Image(systemName: "play.fill")
                                            .font(.headline)
                                            .foregroundStyle(.black)
                                            .frame(width: 48, height: 48)
                                            .background(ZonaAppleTheme.accent, in: RoundedRectangle(cornerRadius: 14))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            }
        }
    }
}
