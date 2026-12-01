import SwiftUI

enum LauncherTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case servers = "Servers"
    case files = "Files"
    case news = "News"
    case settings = "Settings"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .servers: return "server.rack"
        case .files: return "square.and.arrow.down.fill"
        case .news: return "newspaper.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var dataManager: GameDataManager
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedTab: LauncherTab = .home

    private var compact: Bool { horizontalSizeClass == .compact }

    var body: some View {
        ZStack {
            Image("LauncherBackground")
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()

            LinearGradient(
                colors: [.black.opacity(0.14), Color(hex: 0x081020, alpha: 0.84), .black.opacity(0.96)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                if let error = appState.errorMessage {
                    errorBanner(error)
                }
                HStack(spacing: 0) {
                    sidebar
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task {
            dataManager.refreshLocalStats()
            await appState.refresh()
        }
        .alert("Real Life Roleplay", isPresented: $appState.showsRuntimeAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(appState.runtimeMessage)
        }
    }

    private var header: some View {
        HStack(spacing: compact ? 9 : 14) {
            Image("LauncherLogo")
                .resizable()
                .scaledToFit()
                .frame(width: compact ? 46 : 58, height: compact ? 46 : 58)
                .clipShape(RoundedRectangle(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 2) {
                Text("REAL LIFE ROLEPLAY")
                    .font(compact ? .headline.weight(.black) : .title3.weight(.black))
                Text("SA-MP Mobile • iPhone")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if let server = appState.featuredServer, !compact {
                StatusPill(online: server.online, text: server.online ? "\(server.players)/\(server.maxplayers) online" : "Server offline")
            }

            Button {
                Task { await appState.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.headline)
                    .rotationEffect(appState.isRefreshing ? .degrees(180) : .zero)
                    .padding(compact ? 9 : 11)
                    .background(.black.opacity(0.48), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(appState.isRefreshing)
        }
        .padding(.horizontal, compact ? 12 : 20)
        .padding(.vertical, compact ? 8 : 10)
        .background(.black.opacity(0.72))
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.09)).frame(height: 1) }
    }

    private var sidebar: some View {
        VStack(spacing: compact ? 5 : 8) {
            ForEach(LauncherTab.allCases) { tab in
                Button {
                    selectedTab = tab
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: tab.icon).font(compact ? .body.weight(.bold) : .title3.weight(.bold))
                        Text(tab.rawValue)
                            .font(.system(size: compact ? 9 : 11, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(selectedTab == tab ? .black : .white)
                    .frame(width: compact ? 64 : 82, height: compact ? 50 : 62)
                    .background(selectedTab == tab ? ZonaAppleTheme.accent : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 13))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            Text("v\(appState.currentVersion)")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(compact ? 7 : 11)
        .background(.black.opacity(0.68))
        .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.08)).frame(width: 1) }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(message).font(.caption).lineLimit(2)
            Spacer()
            Button("Retry") { Task { await appState.refresh() } }
                .font(.caption.bold())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.red.opacity(0.72))
    }

    @ViewBuilder
    private var content: some View {
        switch selectedTab {
        case .home: HomeView(selectedTab: $selectedTab)
        case .servers: ServersView()
        case .files: DownloadsView()
        case .news: NewsView()
        case .settings: SettingsView()
        }
    }
}
