import Foundation
import Combine

@MainActor
final class SettingsStore: ObservableObject {
    static let defaultAPIBaseURL = "http://192.168.100.210:3332"
    static let defaultRuntimeURLScheme = "reallifegame://connect"
    static let defaultServerHost = "192.168.100.210"
    static let defaultServerPort = 7777

    private enum Key {
        static let nickname = "reallife.nickname"
        static let apiBaseURL = "reallife.apiBaseURL"
        static let gameURLScheme = "reallife.gameURLScheme"
        static let requiresGameData = "reallife.requiresGameData"
        static let musicEnabled = "reallife.musicEnabled"
    }

    private let defaults: UserDefaults

    @Published var nickname: String { didSet { defaults.set(nickname, forKey: Key.nickname) } }
    @Published var apiBaseURL: String { didSet { defaults.set(apiBaseURL, forKey: Key.apiBaseURL) } }
    @Published var gameURLScheme: String { didSet { defaults.set(gameURLScheme, forKey: Key.gameURLScheme) } }
    @Published var requiresGameData: Bool { didSet { defaults.set(requiresGameData, forKey: Key.requiresGameData) } }
    @Published var musicEnabled: Bool { didSet { defaults.set(musicEnabled, forKey: Key.musicEnabled) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        nickname = defaults.string(forKey: Key.nickname) ?? ""
        apiBaseURL = defaults.string(forKey: Key.apiBaseURL) ?? Self.defaultAPIBaseURL
        gameURLScheme = defaults.string(forKey: Key.gameURLScheme) ?? Self.defaultRuntimeURLScheme
        requiresGameData = defaults.object(forKey: Key.requiresGameData) as? Bool ?? true
        musicEnabled = defaults.object(forKey: Key.musicEnabled) as? Bool ?? true
    }

    func restoreDefaults() {
        nickname = ""
        apiBaseURL = Self.defaultAPIBaseURL
        gameURLScheme = Self.defaultRuntimeURLScheme
        requiresGameData = true
        musicEnabled = true
    }
}
