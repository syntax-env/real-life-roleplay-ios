import Foundation

struct APIClient {
    let baseURL: URL
    private let decoder = JSONDecoder()
    private let session: URLSession

    init(baseURLString: String) throws {
        let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              ["https", "http"].contains(scheme),
              components.host != nil else {
            throw APIError.invalidBaseURL
        }
        components.path = components.path.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard let url = components.url else { throw APIError.invalidBaseURL }
        baseURL = url

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 180
        configuration.timeoutIntervalForResource = 900
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = true
        configuration.httpAdditionalHeaders = [
            "Accept": "application/json",
            "User-Agent": "RealLifeRoleplay/0.9 iOS"
        ]
        session = URLSession(configuration: configuration)
    }

    func fetchClientConfig() async throws -> ClientConfigEnvelope {
        try await getFirst(paths: ["client_config.json", "api/config", "api/client_config"])
    }

    func fetchHostedServers() async throws -> HostedServersEnvelope {
        try await getFirst(paths: ["api/hosted", "hosted.json"])
    }

    func fetchNews() async throws -> NewsEnvelope {
        try await getFirst(paths: ["api/news"])
    }

    func fetchManifest() async throws -> DataManifest {
        try await getFirst(paths: ["api/files", "gerar_arquivos.php", "files.json"])
    }

    func resolveRemoteURL(_ value: String) throws -> URL {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw APIError.invalidRemoteURL(value) }
        if let absolute = URL(string: trimmed), absolute.scheme != nil {
            return absolute
        }
        guard let relative = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL else {
            throw APIError.invalidRemoteURL(value)
        }
        return relative
    }

    private func getFirst<T: Decodable>(paths: [String]) async throws -> T {
        var lastError: Error = APIError.invalidResponse
        for path in paths {
            do { return try await get(path: path) }
            catch { lastError = error }
        }
        throw lastError
    }

    private func get<T: Decodable>(path: String) async throws -> T {
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let url = clean.isEmpty ? baseURL : baseURL.appendingPathComponent(clean)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            let body = try? JSONSerialization.jsonObject(with: data)
            let message = (body as? [String: Any])?["message"] as? String
            throw APIError.httpStatus(http.statusCode, message)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error)
        }
    }
}

enum APIError: LocalizedError {
    case invalidBaseURL
    case invalidRemoteURL(String)
    case invalidResponse
    case httpStatus(Int, String?)
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "Invalid API URL. Use a full HTTP or HTTPS address."
        case .invalidRemoteURL(let value):
            return "The API returned an invalid file URL: \(value)"
        case .invalidResponse:
            return "The API returned an invalid response."
        case .httpStatus(let code, let message):
            if let message, !message.isEmpty { return "\(message) (HTTP \(code))." }
            return "The API responded with HTTP status \(code)."
        case .decoding(let error):
            return "Could not decode API response: \(error.localizedDescription)"
        }
    }
}
