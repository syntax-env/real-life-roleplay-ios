import SwiftUI

struct NewsView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            if appState.news.isEmpty {
                EmptyState(icon: "newspaper", title: "No news", message: appState.errorMessage ?? "The API has not published any news yet.")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16)], spacing: 16) {
                        ForEach(appState.news) { item in
                            GlassPanel {
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(item.tag ?? "NEWS")
                                        .font(.caption2.weight(.black))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 9).padding(.vertical, 5)
                                        .background(ZonaAppleTheme.accent, in: Capsule())
                                    Text(item.title).font(.title3.weight(.black))
                                    Text(item.description)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    if let button = item.button, !button.isEmpty {
                                        Text(button.uppercased())
                                            .font(.caption.weight(.black))
                                            .foregroundStyle(ZonaAppleTheme.violet)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(18)
                }
            }
        }
    }
}
