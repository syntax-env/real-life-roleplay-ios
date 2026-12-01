import SwiftUI

extension Color {
    init(hex: UInt, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255,
            opacity: alpha
        )
    }
}

enum ZonaAppleTheme {
    static let accent = Color(hex: 0x55D9FF)
    static let blue = Color(hex: 0x4D7CFF)
    static let violet = Color(hex: 0xA66BFF)
    static let lime = Color(hex: 0x7CFFB2)
    static let warning = Color(hex: 0xFFB84D)
    static let panel = Color.black.opacity(0.56)
    static let panelStrong = Color(hex: 0x0A1020, alpha: 0.84)
    static let border = Color.white.opacity(0.14)
}
