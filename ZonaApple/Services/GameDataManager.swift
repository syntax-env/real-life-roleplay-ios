import Foundation
import Combine
import CryptoKit

@MainActor
final class GameDataManager: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case downloading
        case importing
        case complete
        case failed(String)

        var title: String {
            switch self {
            case .idle: return "Idle"
            case .checking: return "Checking files"
            case .downloading: return "Downloading files"
            case .importing: return "Importing files"
            case .complete: return "Ready"
            case .failed: return "Failed"
            }
        }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var currentFile = ""
    @Published private(set) var localFileCount = 0
    @Published private(set) var localBytes: Int64 = 0
    @Published private(set) var lastMessage = "No verification run yet."
    @Published private(set) var installedRevision: String?

    private let fileManager = FileManager.default
    private var cancellationRequested = false

    var hasLocalData: Bool { localFileCount > 0 && localBytes > 0 }

    var rootDirectory: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base
            .appendingPathComponent("ZonaApple", isDirectory: true)
            .appendingPathComponent("GameData", isDirectory: true)
    }

    private var metadataURL: URL {
        rootDirectory.appendingPathComponent(".zonaapple-manifest.json", isDirectory: false)
    }

    func refreshLocalStats() {
        do {
            try prepareRootDirectory()
            let stats = try directoryStats(at: rootDirectory)
            localFileCount = stats.count
            localBytes = stats.bytes
            installedRevision = readInstalledRevision()
            if stats.count > 0, state == .idle {
                state = .complete
                lastMessage = "Local game data found in Real Life Roleplay sandbox."
            }
        } catch {
            state = .failed(error.localizedDescription)
            lastMessage = error.localizedDescription
        }
    }

    func sync(apiBaseURL: String) async {
        guard state != .downloading && state != .checking else { return }
        cancellationRequested = false
        state = .checking
        progress = 0
        currentFile = ""
        lastMessage = "Fetching manifest from API..."

        do {
            let api = try APIClient(baseURLString: apiBaseURL)
            let manifest = try await api.fetchManifest()
            guard manifest.dataReady != false, manifest.ok != false, manifest.success != false else {
                throw GameDataError.manifestUnavailable(manifest.message ?? "Game data is not available on the server.")
            }
            try prepareRootDirectory()

            let validFiles = manifest.files.filter {
                !$0.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard !validFiles.isEmpty else { throw GameDataError.emptyManifest }

            var pending: [ManifestFile] = []
            for file in validFiles {
                if cancellationRequested { throw CancellationError() }
                currentFile = file.path
                lastMessage = "Checking \(file.path)"
                if try await needsDownload(file) { pending.append(file) }
            }

            guard !pending.isEmpty else {
                progress = 1
                state = .complete
                currentFile = ""
                lastMessage = "All manifest files are up to date."
                try writeMetadata(revision: manifest.revision, totalFiles: validFiles.count, totalSize: manifest.totalSize)
                refreshLocalStats()
                return
            }

            state = .downloading
            let expectedBytes = max(1, pending.reduce(Int64(0)) { $0 + max(0, $1.size) })
            var completedBytes: Int64 = 0

            for file in pending {
                if cancellationRequested { throw CancellationError() }
                currentFile = file.path
                lastMessage = "Downloading \(file.path)"
                let remoteURL = try api.resolveRemoteURL(file.url)
                let destination = try safeDestination(for: file.path)
                try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

                let downloadedSize = try await downloadWithRetry(remoteURL, file: file, destination: destination, attempts: 3)
                completedBytes += max(file.size, downloadedSize)
                progress = min(1, Double(completedBytes) / Double(expectedBytes))
            }

            try writeMetadata(revision: manifest.revision, totalFiles: validFiles.count, totalSize: manifest.totalSize)
            progress = 1
            state = .complete
            currentFile = ""
            lastMessage = "Sync complete and files verified."
            refreshLocalStats()
        } catch is CancellationError {
            state = .idle
            currentFile = ""
            lastMessage = "Sync cancelled."
        } catch {
            state = .failed(error.localizedDescription)
            currentFile = ""
            lastMessage = error.localizedDescription
        }
    }

    func cancelSync() {
        cancellationRequested = true
        BackgroundDataDownloader.shared.cancelAll()
    }

    func importFolder(_ source: URL) async {
        cancellationRequested = false
        state = .importing
        progress = 0
        currentFile = source.lastPathComponent
        lastMessage = "Importing selected folder..."
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        do {
            try prepareRootDirectory()
            let files = try recursiveFiles(in: source)
            let total = max(1, files.count)
            for (index, file) in files.enumerated() {
                if cancellationRequested { throw CancellationError() }
                let relative = file.path.replacingOccurrences(of: source.path + "/", with: "")
                let destination = try safeDestination(for: relative)
                currentFile = relative
                try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
                try fileManager.copyItem(at: file, to: destination)
                progress = Double(index + 1) / Double(total)
            }
            try? fileManager.removeItem(at: metadataURL)
            state = .complete
            currentFile = ""
            lastMessage = "Import complete. Use Sync API to verify and complete files."
            refreshLocalStats()
        } catch is CancellationError {
            state = .idle
            currentFile = ""
            lastMessage = "Import cancelled."
        } catch {
            state = .failed(error.localizedDescription)
            lastMessage = error.localizedDescription
        }
    }

    func clearLocalData() throws {
        if fileManager.fileExists(atPath: rootDirectory.path) {
            try fileManager.removeItem(at: rootDirectory)
        }
        try prepareRootDirectory()
        localFileCount = 0
        localBytes = 0
        installedRevision = nil
        progress = 0
        state = .idle
        lastMessage = "Local data cleared."
    }

    private func prepareRootDirectory() throws {
        try fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableRoot = rootDirectory
        try? mutableRoot.setResourceValues(values)
        try? fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: rootDirectory.path
        )
    }

    private func needsDownload(_ file: ManifestFile) async throws -> Bool {
        let local = try safeDestination(for: file.path)
        guard fileManager.fileExists(atPath: local.path) else { return true }
        let attributes = try fileManager.attributesOfItem(atPath: local.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        if file.size > 0 && size != file.size { return true }

        if let expectedSHA = normalizedHash(file.sha256), !expectedSHA.isEmpty {
            let actual = try await sha256(of: local)
            return actual != expectedSHA
        }
        return false
    }

    private func downloadWithRetry(_ remoteURL: URL, file: ManifestFile, destination: URL, attempts: Int) async throws -> Int64 {
        var lastError: Error = GameDataError.downloadFailed(file.path)
        for attempt in 1...max(1, attempts) {
            if cancellationRequested { throw CancellationError() }
            do {
                return try await BackgroundDataDownloader.shared.download(
                    remoteURL: remoteURL,
                    relativePath: file.path,
                    destination: destination,
                    expectedSize: file.size,
                    expectedSHA256: normalizedHash(file.sha256)
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if attempt < attempts {
                    lastMessage = "Temporary failure on \(file.path). Retrying (\(attempt + 1)/\(attempts))..."
                    try await Task.sleep(nanoseconds: UInt64(attempt) * 700_000_000)
                }
            }
        }
        throw lastError
    }

    private func normalizedHash(_ value: String?) -> String? {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func sha256(of url: URL) async throws -> String {
        try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hasher = SHA256()
            while true {
                let data = try handle.read(upToCount: 4 * 1024 * 1024) ?? Data()
                if data.isEmpty { break }
                hasher.update(data: data)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    private func safeDestination(for relativePath: String) throws -> URL {
        let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
        let components = normalized.split(separator: "/").map(String.init)
        guard !components.isEmpty,
              !components.contains(".."),
              !normalized.hasPrefix("/"),
              !normalized.contains("\0") else {
            throw GameDataError.unsafePath(relativePath)
        }
        let destination = components.reduce(rootDirectory) { $0.appendingPathComponent($1) }.standardizedFileURL
        let rootPath = rootDirectory.standardizedFileURL.path
        guard destination.path == rootPath || destination.path.hasPrefix(rootPath + "/") else {
            throw GameDataError.unsafePath(relativePath)
        }
        return destination
    }

    private func recursiveFiles(in directory: URL) throws -> [URL] {
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            if values.isRegularFile == true { files.append(url) }
        }
        return files
    }

    private func directoryStats(at directory: URL) throws -> (count: Int, bytes: Int64) {
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return (0, 0) }
        var count = 0
        var bytes: Int64 = 0
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values.isRegularFile == true {
                count += 1
                bytes += Int64(values.fileSize ?? 0)
            }
        }
        return (count, bytes)
    }

    private func writeMetadata(revision: String?, totalFiles: Int, totalSize: Int64?) throws {
        let payload: [String: Any] = [
            "revision": revision ?? "",
            "total_files": totalFiles,
            "total_size": totalSize ?? 0,
            "synced_at": ISO8601DateFormatter().string(from: Date())
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: metadataURL, options: .atomic)
    }

    private func readInstalledRevision() -> String? {
        guard let data = try? Data(contentsOf: metadataURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let revision = object["revision"] as? String,
              !revision.isEmpty else { return nil }
        return revision
    }
}

final class BackgroundDataDownloader: NSObject, URLSessionDownloadDelegate, URLSessionTaskDelegate {
    static let shared = BackgroundDataDownloader()
    static let sessionIdentifier = "com.reallife.game.data.background"

    private struct Descriptor: Codable {
        let relativePath: String
        let destinationPath: String
        let expectedSize: Int64
        let expectedSHA256: String?
    }

    private let lock = NSLock()
    private var continuations: [Int: CheckedContinuation<Int64, Error>] = [:]
    private var systemCompletionHandler: (() -> Void)?

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 24 * 60 * 60
        configuration.waitsForConnectivity = true
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        configuration.allowsCellularAccess = true
        configuration.httpAdditionalHeaders = ["User-Agent": "RealLifeRoleplay/0.9 iOS"]
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    private override init() { super.init() }

    func attachSystemCompletionHandler(_ handler: @escaping () -> Void) {
        lock.lock()
        systemCompletionHandler = handler
        lock.unlock()
        _ = session
    }

    func download(
        remoteURL: URL,
        relativePath: String,
        destination: URL,
        expectedSize: Int64,
        expectedSHA256: String?
    ) async throws -> Int64 {
        var request = URLRequest(url: remoteURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 60

        let descriptor = Descriptor(
            relativePath: relativePath,
            destinationPath: destination.path,
            expectedSize: expectedSize,
            expectedSHA256: expectedSHA256
        )
        let descriptorData = try JSONEncoder().encode(descriptor)
        let task = session.downloadTask(with: request)
        task.taskDescription = descriptorData.base64EncodedString()

        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                continuations[task.taskIdentifier] = continuation
                lock.unlock()
                task.resume()
            }
        }, onCancel: {
            task.cancel()
        })
    }

    func cancelAll() {
        session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard let response = downloadTask.response as? HTTPURLResponse,
                  (200...299).contains(response.statusCode) else {
                throw GameDataError.downloadFailed(descriptor(for: downloadTask)?.relativePath ?? "arquivo")
            }
            guard let descriptor = descriptor(for: downloadTask) else {
                throw GameDataError.downloadFailed("arquivo sem metadados")
            }

            let attributes = try FileManager.default.attributesOfItem(atPath: location.path)
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            if descriptor.expectedSize > 0 && size != descriptor.expectedSize {
                throw GameDataError.sizeMismatch(descriptor.relativePath, expected: descriptor.expectedSize, received: size)
            }
            if let expected = descriptor.expectedSHA256?.lowercased(), !expected.isEmpty {
                let actual = try Self.sha256(of: location)
                guard actual == expected else { throw GameDataError.hashMismatch(descriptor.relativePath) }
            }

            let destination = URL(fileURLWithPath: descriptor.destinationPath)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: destination.path
            )
            resume(taskID: downloadTask.taskIdentifier, result: .success(size))
        } catch {
            resume(taskID: downloadTask.taskIdentifier, result: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let mapped: Error
        if (error as NSError).code == NSURLErrorCancelled {
            mapped = CancellationError()
        } else {
            mapped = error
        }
        resume(taskID: task.taskIdentifier, result: .failure(mapped))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        let handler = systemCompletionHandler
        systemCompletionHandler = nil
        lock.unlock()
        DispatchQueue.main.async { handler?() }
    }

    private func descriptor(for task: URLSessionTask) -> Descriptor? {
        guard let raw = task.taskDescription,
              let data = Data(base64Encoded: raw) else { return nil }
        return try? JSONDecoder().decode(Descriptor.self, from: data)
    }

    private func resume(taskID: Int, result: Result<Int64, Error>) {
        lock.lock()
        let continuation = continuations.removeValue(forKey: taskID)
        lock.unlock()
        continuation?.resume(with: result)
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 4 * 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

enum GameDataError: LocalizedError {
    case manifestUnavailable(String)
    case emptyManifest
    case downloadFailed(String)
    case sizeMismatch(String, expected: Int64, received: Int64)
    case hashMismatch(String)
    case unsafePath(String)

    var errorDescription: String? {
        switch self {
        case .manifestUnavailable(let message): return message
        case .emptyManifest: return "The API reported data ready, but returned an empty manifest."
        case .downloadFailed(let file): return "Failed to download \(file)."
        case .sizeMismatch(let file, let expected, let received): return "Size mismatch on \(file): expected \(expected), received \(received)."
        case .hashMismatch(let file): return "SHA-256 verification failed on \(file). The file was discarded and must be downloaded again."
        case .unsafePath(let path): return "The manifest contains an unsafe path: \(path)"
        }
    }
}
