import SwiftUI

struct GlassPanel<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(18)
            .background(ZonaAppleTheme.panelStrong, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(ZonaAppleTheme.border, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.34), radius: 18, y: 10)
    }
}

struct StatusPill: View {
    let online: Bool
    let text: String

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(online ? ZonaAppleTheme.lime : .red)
                .frame(width: 8, height: 8)
            Text(text)
                .font(.caption.weight(.bold))
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(.black.opacity(0.48), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.12)))
    }
}

struct ZonaApplePrimaryButton: View {
    let title: String
    let systemImage: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.headline.weight(.black))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .foregroundStyle(disabled ? .white.opacity(0.72) : .black)
                .background(
                    disabled ? AnyShapeStyle(Color.gray.opacity(0.55)) : AnyShapeStyle(
                        LinearGradient(colors: [ZonaAppleTheme.accent, ZonaAppleTheme.lime], startPoint: .leading, endPoint: .trailing)
                    ),
                    in: RoundedRectangle(cornerRadius: 14)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 42, weight: .bold))
                .foregroundStyle(ZonaAppleTheme.accent)
            Text(title).font(.title3.bold())
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }
}
