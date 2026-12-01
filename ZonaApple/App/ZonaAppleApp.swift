import SwiftUI
import UIKit

final class ZonaAppleAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == BackgroundDataDownloader.sessionIdentifier else {
            completionHandler()
            return
        }
        BackgroundDataDownloader.shared.attachSystemCompletionHandler(completionHandler)
    }
}

@main
struct ZonaAppleApp: App {
    @UIApplicationDelegateAdaptor(ZonaAppleAppDelegate.self) private var appDelegate
    @StateObject private var settings: SettingsStore
    @StateObject private var dataManager: GameDataManager
    @StateObject private var appState: AppState

    init() {
        let settings = SettingsStore()
        let dataManager = GameDataManager()
        _settings = StateObject(wrappedValue: settings)
        _dataManager = StateObject(wrappedValue: dataManager)
        _appState = StateObject(wrappedValue: AppState(settings: settings, dataManager: dataManager))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(dataManager)
                .environmentObject(appState)
                .preferredColorScheme(.dark)
        }
    }
}
