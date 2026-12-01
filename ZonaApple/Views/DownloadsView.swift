import SwiftUI
import UniformTypeIdentifiers

struct DownloadsView: View {
    @EnvironmentObject private var dataManager: GameDataManager
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showsImporter = false
    @State private var showsClearConfirmation = false

    private var compact: Bool { horizontalSizeClass == .compact }

    var body: some View {
        ScrollView {
            Group {
                if compact {
                    VStack(spacing: 14) { downloadPanel; storagePanel }
                } else {
                    HStack(alignment: .top, spacing: 18) {
                        downloadPanel.frame(maxWidth: .infinity)
                        storagePanel.frame(width: 330)
                    }
                }
            }
            .padding(compact ? 12 : 22)
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                Task { await dataManager.importFolder(url) }
            }
        }
        .confirmationDialog("Delete all local files?", isPresented: $showsClearConfirmation, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { try? dataManager.clearLocalData() }
            Button("Cancel", role: .cancel) { }
        }
    }

    private var downloadPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 15) {
                Label("GAME DATA", systemImage: "externaldrive.fill")
                    .font(.title2.weight(.black))
                Text(dataManager.state.title)
                    .font(.headline)
                    .foregroundStyle(ZonaAppleTheme.accent)
                Text(dataManager.lastMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                ProgressView(value: dataManager.progress)
                    .tint(ZonaAppleTheme.accent)
                if !dataManager.currentFile.isEmpty {
                    Text(dataManager.currentFile)
                        .font(.caption2.monospaced())
                        .lineLimit(2)
                }
                if compact {
                    VStack(spacing: 10) { actionButtons }
                } else {
                    HStack(spacing: 10) { actionButtons }
                }
                if dataManager.state == .downloading || dataManager.state == .checking || dataManager.state == .importing {
                    Button(role: .destructive) { dataManager.cancelSync() } label: {
                        Label("Cancel operation", systemImage: "xmark.circle")
                    }
                    .font(.caption.bold())
                }
            }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        ZonaApplePrimaryButton(title: "SYNC FROM API", systemImage: "arrow.down.circle.fill") {
            Task { await dataManager.sync(apiBaseURL: settings.apiBaseURL) }
        }
        ZonaApplePrimaryButton(title: "IMPORT FOLDER", systemImage: "folder.badge.plus") {
            showsImporter = true
        }
    }

    private var storagePanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                Text("LOCAL STORAGE")
                    .font(.caption.weight(.black))
                    .foregroundStyle(ZonaAppleTheme.violet)
                stat("Files", value: "\(dataManager.localFileCount)")
                stat("Size", value: ZonaAppleFormatters.bytes.string(fromByteCount: dataManager.localBytes))
                stat("Folder", value: "Library/Application Support/ZonaApple/GameData")
                if let revision = dataManager.installedRevision {
                    stat("Revision", value: String(revision.prefix(16)))
                }
                Divider().overlay(.white.opacity(0.12))
                Text("On iOS, game data is stored inside the com.reallife.game app sandbox. The launcher verifies file size and SHA-256 checksums when provided by the API.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(role: .destructive) { showsClearConfirmation = true } label: {
                    Label("Clear local data", systemImage: "trash.fill")
                }
                .font(.subheadline.bold())
            }
        }
    }

    private func stat(_ label: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .fontWeight(.bold)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.subheadline)
    }
}
