import Foundation
import UIKit

@_silgen_name("zonaapple_runtime_is_ready")
private func zonaAppleRuntimeIsReady() -> Int32

@_silgen_name("zonaapple_runtime_launch_v2")
private func zonaAppleRuntimeLaunchV2(
    _ host: UnsafePointer<CChar>,
    _ port: UInt16,
    _ nickname: UnsafePointer<CChar>,
    _ dataPath: UnsafePointer<CChar>,
    _ apiBaseURL: UnsafePointer<CChar>
) -> Int32

@MainActor
protocol GameRuntimeBridge {
    var isAvailable: Bool { get }
    func launch(server: GameServer, nickname: String, dataDirectory: URL, apiBaseURL: String) async throws -> Bool
}

/// Ponte estável compilada dentro do próprio app.
/// O adapter Objective-C++ só informa disponibilidade quando um engine iOS real
/// implementando `zonaapple_engine_is_ready` e `zonaapple_engine_launch` foi vinculado.
@MainActor
struct EmbeddedGameRuntimeBridge: GameRuntimeBridge {
    var isAvailable: Bool { zonaAppleRuntimeIsReady() == 1 }

    func launch(server: GameServer, nickname: String, dataDirectory: URL, apiBaseURL: String) async throws -> Bool {
        guard isAvailable else { return false }
        let result: Int32 = server.ip.withCString { host in
            nickname.withCString { nick in
                dataDirectory.path.withCString { dataPath in
                    apiBaseURL.withCString { api in
                        zonaAppleRuntimeLaunchV2(host, UInt16(clamping: server.port), nick, dataPath, api)
                    }
                }
            }
        }
        guard result == 0 else { throw RuntimeBridgeError.engineFailed(code: result) }
        return true
    }
}

@MainActor
struct ExternalGameRuntimeBridge: GameRuntimeBridge {
    let urlScheme: String

    private var probeURL: URL? {
        let raw = urlScheme.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let base = raw.contains("://") ? raw : "\(raw)://connect"
        return URL(string: base)
    }

    var isAvailable: Bool {
        guard let probeURL else { return false }
        return UIApplication.shared.canOpenURL(probeURL)
    }

    func launch(server: GameServer, nickname: String, dataDirectory: URL, apiBaseURL: String) async throws -> Bool {
        let raw = urlScheme.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw RuntimeBridgeError.missingScheme }

        let base = raw.contains("://") ? raw : "\(raw)://connect"
        guard var components = URLComponents(string: base) else { throw RuntimeBridgeError.invalidScheme }
        components.queryItems = [
            URLQueryItem(name: "host", value: server.ip),
            URLQueryItem(name: "port", value: String(server.port)),
            URLQueryItem(name: "nickname", value: nickname),
            URLQueryItem(name: "api", value: apiBaseURL),
            URLQueryItem(name: "launcher_bundle", value: Bundle.main.bundleIdentifier ?? "com.reallife.game")
        ]
        guard let url = components.url else { throw RuntimeBridgeError.invalidScheme }

        return await withCheckedContinuation { continuation in
            UIApplication.shared.open(url, options: [:]) { success in
                continuation.resume(returning: success)
            }
        }
    }
}

@MainActor
struct RuntimeBridgeCoordinator {
    let externalScheme: String

    var hasEmbeddedRuntime: Bool { EmbeddedGameRuntimeBridge().isAvailable }
    var hasExternalRuntime: Bool { ExternalGameRuntimeBridge(urlScheme: externalScheme).isAvailable }

    func launch(server: GameServer, nickname: String, dataDirectory: URL, apiBaseURL: String) async throws -> RuntimeLaunchResult {
        let embedded = EmbeddedGameRuntimeBridge()
        if embedded.isAvailable {
            let started = try await embedded.launch(server: server, nickname: nickname, dataDirectory: dataDirectory, apiBaseURL: apiBaseURL)
            return started ? .embedded : .failed
        }

        let external = ExternalGameRuntimeBridge(urlScheme: externalScheme)
        guard external.isAvailable else { return .unavailable }
        let opened = try await external.launch(server: server, nickname: nickname, dataDirectory: dataDirectory, apiBaseURL: apiBaseURL)
        return opened ? .external : .unavailable
    }
}

enum RuntimeLaunchResult {
    case embedded
    case external
    case unavailable
    case failed
}

enum RuntimeBridgeError: LocalizedError {
    case missingScheme
    case invalidScheme
    case engineFailed(code: Int32)

    var errorDescription: String? {
        switch self {
        case .missingScheme:
            return "No runtime URL scheme is configured."
        case .invalidScheme:
            return "The configured URL scheme is invalid."
        case .engineFailed(let code):
            return "The iOS runtime loaded, but the engine refused to start (code \(code))."
        }
    }
}
