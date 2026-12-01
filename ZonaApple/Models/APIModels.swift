import Foundation

struct ClientConfigEnvelope: Decodable {
    let ok: Bool?
    let success: Bool?
    let versionCode: Int?
    let versionName: String?
    let forceUpdate: Bool?
    let filesURL: String?
    let hostedURL: String?
    let playersURL: String?
    let siteURL: String?
    let discordURL: String?
    let whatsappURL: String?
    let ios: IOSDistributionInfo?

    enum CodingKeys: String, CodingKey {
        case ok, success
        case versionCode = "version_code"
        case versionName = "version_name"
        case forceUpdate = "force_update"
        case filesURL = "files_url"
        case hostedURL = "hosted_url"
        case playersURL = "players_url"
        case siteURL = "site_url"
        case discordURL = "discord_url"
        case whatsappURL = "whatsapp_url"
        case platforms
    }

    enum PlatformKeys: String, CodingKey { case ios }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok)
        success = try container.decodeIfPresent(Bool.self, forKey: .success)
        versionCode = try container.decodeIfPresent(Int.self, forKey: .versionCode)
        versionName = try container.decodeIfPresent(String.self, forKey: .versionName)
        forceUpdate = try container.decodeIfPresent(Bool.self, forKey: .forceUpdate)
        filesURL = try container.decodeIfPresent(String.self, forKey: .filesURL)
        hostedURL = try container.decodeIfPresent(String.self, forKey: .hostedURL)
        playersURL = try container.decodeIfPresent(String.self, forKey: .playersURL)
        siteURL = try container.decodeIfPresent(String.self, forKey: .siteURL)
        discordURL = try container.decodeIfPresent(String.self, forKey: .discordURL)
        whatsappURL = try container.decodeIfPresent(String.self, forKey: .whatsappURL)
        if let platforms = try? container.nestedContainer(keyedBy: PlatformKeys.self, forKey: .platforms) {
            ios = try platforms.decodeIfPresent(IOSDistributionInfo.self, forKey: .ios)
        } else {
            ios = nil
        }
    }
}

struct IOSDistributionInfo: Decodable {
    let enabled: Bool?
    let versionCode: Int?
    let versionName: String?
    let minimumIOS: String?
    let bundleID: String?
    let appStoreURL: String?
    let testFlightURL: String?
    let ipaURL: String?
    let installURL: String?
    let runtimeAvailable: Bool?
    let runtimeMode: String?
    let gtaHostRuntimeReady: Bool?
    let sampTransportReady: Bool?
    let sampProtocol: String?
    let gameplayBridgeReady: Bool?
    let remotePedBridgeReady: Bool?
    let onFootSyncReady: Bool?
    let supportedGTAShortVersion: String?
    let supportedGTABuild: String?
    let serverHost: String?
    let serverPort: Int?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case enabled
        case versionCode = "version_code"
        case versionName = "version_name"
        case minimumIOS = "minimum_ios"
        case bundleID = "bundle_id"
        case appStoreURL = "app_store_url"
        case testFlightURL = "testflight_url"
        case ipaURL = "ipa_url"
        case installURL = "install_url"
        case runtimeAvailable = "runtime_available"
        case runtimeMode = "runtime_mode"
        case gtaHostRuntimeReady = "gta_host_runtime_ready"
        case sampTransportReady = "samp_transport_ready"
        case sampProtocol = "samp_protocol"
        case gameplayBridgeReady = "gameplay_bridge_ready"
        case remotePedBridgeReady = "remote_ped_bridge_ready"
        case onFootSyncReady = "onfoot_sync_ready"
        case supportedGTAShortVersion = "supported_gta_short_version"
        case supportedGTABuild = "supported_gta_build"
        case serverHost = "server_host"
        case serverPort = "server_port"
        case message
    }

    var preferredDistributionURL: String? {
        [testFlightURL, appStoreURL, installURL, ipaURL]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
    }
}

struct HostedServersEnvelope: Decodable {
    let ok: Bool?
    let success: Bool?
    let total: Int?
    let servers: [GameServer]

    enum CodingKeys: String, CodingKey { case ok, success, total, servers, hosted }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok)
        success = try container.decodeIfPresent(Bool.self, forKey: .success)
        total = try container.decodeIfPresent(Int.self, forKey: .total)
        let primaryServers = try container.decodeIfPresent([GameServer].self, forKey: .servers)
        let hostedServers = try container.decodeIfPresent([GameServer].self, forKey: .hosted)
        servers = primaryServers ?? hostedServers ?? []
    }
}

struct GameServer: Decodable, Identifiable, Hashable {
    let serverID: String?
    let name: String
    let ip: String
    let port: Int
    let mode: String?
    let language: String?
    let featured: Bool?
    let online: Bool
    let hostname: String?
    let gamemode: String?
    let mapname: String?
    let password: Int?
    let players: Int
    let maxplayers: Int
    let ping: Int
    let whatsappURL: String?
    let discordURL: String?

    var id: String { serverID ?? "\(ip):\(port)" }
    var displayName: String { hostname?.nonEmpty ?? name }
    var displayMode: String { gamemode?.nonEmpty ?? mode?.nonEmpty ?? "SA-MP / open.mp" }

    enum CodingKeys: String, CodingKey {
        case serverID = "id"
        case name, ip, host, address, port, mode, language, featured, online, hostname, gamemode, mapname, password, players, maxplayers, ping
        case whatsappURL = "whatsapp_url"
        case discordURL = "discord_url"
    }

    init(
        serverID: String? = "real-life-rp",
        name: String = "Real Life Roleplay",
        ip: String = SettingsStore.defaultServerHost,
        port: Int = SettingsStore.defaultServerPort,
        mode: String? = "Real Life Roleplay",
        language: String? = "EN",
        featured: Bool? = true,
        online: Bool = false,
        hostname: String? = nil,
        gamemode: String? = nil,
        mapname: String? = "San Andreas",
        password: Int? = 0,
        players: Int = 0,
        maxplayers: Int = 120,
        ping: Int = 0,
        whatsappURL: String? = nil,
        discordURL: String? = nil
    ) {
        self.serverID = serverID
        self.name = name
        self.ip = ip
        self.port = port
        self.mode = mode
        self.language = language
        self.featured = featured
        self.online = online
        self.hostname = hostname
        self.gamemode = gamemode
        self.mapname = mapname
        self.password = password
        self.players = players
        self.maxplayers = maxplayers
        self.ping = ping
        self.whatsappURL = whatsappURL
        self.discordURL = discordURL
    }

    static var zonaAppleFallback: GameServer {
        GameServer()
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverID = try c.decodeIfPresent(String.self, forKey: .serverID)
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? "Real Life Roleplay"
        let primaryIP = try c.decodeIfPresent(String.self, forKey: .ip)
        let hostIP = try c.decodeIfPresent(String.self, forKey: .host)
        let addressIP = try c.decodeIfPresent(String.self, forKey: .address)
        ip = primaryIP ?? hostIP ?? addressIP ?? SettingsStore.defaultServerHost
        port = (try c.decodeIfPresent(Int.self, forKey: .port)) ?? SettingsStore.defaultServerPort
        mode = try c.decodeIfPresent(String.self, forKey: .mode)
        language = try c.decodeIfPresent(String.self, forKey: .language)
        featured = try c.decodeIfPresent(Bool.self, forKey: .featured)
        online = (try c.decodeIfPresent(Bool.self, forKey: .online)) ?? false
        hostname = try c.decodeIfPresent(String.self, forKey: .hostname)
        gamemode = try c.decodeIfPresent(String.self, forKey: .gamemode)
        mapname = try c.decodeIfPresent(String.self, forKey: .mapname)
        password = try c.decodeIfPresent(Int.self, forKey: .password)
        players = (try c.decodeIfPresent(Int.self, forKey: .players)) ?? 0
        maxplayers = (try c.decodeIfPresent(Int.self, forKey: .maxplayers)) ?? 0
        ping = (try c.decodeIfPresent(Int.self, forKey: .ping)) ?? 0
        whatsappURL = try c.decodeIfPresent(String.self, forKey: .whatsappURL)
        discordURL = try c.decodeIfPresent(String.self, forKey: .discordURL)
    }
}

struct NewsEnvelope: Decodable {
    let ok: Bool?
    let success: Bool?
    let items: [NewsItem]

    enum CodingKeys: String, CodingKey { case ok, success, news, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        success = try c.decodeIfPresent(Bool.self, forKey: .success)
        let newsItems = try c.decodeIfPresent([NewsItem].self, forKey: .news)
        let alternateItems = try c.decodeIfPresent([NewsItem].self, forKey: .items)
        items = newsItems ?? alternateItems ?? []
    }
}

struct NewsItem: Decodable, Identifiable, Hashable {
    let id: Int
    let tag: String?
    let title: String
    let description: String
    let button: String?
    let imageURL: String?

    enum CodingKeys: String, CodingKey { case id, tag, title, description, button, imageURL = "image_url" }
}

struct DataManifest: Decodable {
    let ok: Bool?
    let success: Bool?
    let dataReady: Bool?
    let message: String?
    let revision: String?
    let totalFiles: Int?
    let totalSize: Int64?
    let files: [ManifestFile]
    let missingRequired: [String]?
    let validationWarnings: [String]?

    enum CodingKeys: String, CodingKey {
        case ok, success, message, revision, files
        case dataReady = "data_ready"
        case totalFiles = "total_files"
        case totalSize = "total_size"
        case missingRequired = "missing_required"
        case validationWarnings = "validation_warnings"
    }
}

struct ManifestFile: Decodable, Hashable {
    let path: String
    let url: String
    let size: Int64
    let md5: String?
    let sha256: String?
    let lastModified: Int64?

    enum CodingKeys: String, CodingKey {
        case path, file, url, dataURL = "data_url", size, md5, hash, sha256
        case lastModified = "last_modified"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primaryPath = try c.decodeIfPresent(String.self, forKey: .path)
        let alternatePath = try c.decodeIfPresent(String.self, forKey: .file)
        path = primaryPath ?? alternatePath ?? ""
        let primaryURL = try c.decodeIfPresent(String.self, forKey: .url)
        let alternateURL = try c.decodeIfPresent(String.self, forKey: .dataURL)
        url = primaryURL ?? alternateURL ?? ""
        size = (try c.decodeIfPresent(Int64.self, forKey: .size)) ?? 0
        let primaryHash = try c.decodeIfPresent(String.self, forKey: .md5)
        let alternateHash = try c.decodeIfPresent(String.self, forKey: .hash)
        md5 = primaryHash ?? alternateHash
        sha256 = try c.decodeIfPresent(String.self, forKey: .sha256)
        lastModified = try c.decodeIfPresent(Int64.self, forKey: .lastModified)
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
