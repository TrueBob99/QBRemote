import Foundation

public struct ServerState: Sendable, Hashable {
    public var downloadSpeed: Int64 = 0
    public var uploadSpeed: Int64 = 0
    public var downloadedSession: Int64 = 0
    public var uploadedSession: Int64 = 0
    public var downloadedAllTime: Int64 = 0
    public var uploadedAllTime: Int64 = 0
    /// Active global limits in bytes/s; 0 means unlimited.
    public var downloadLimit: Int64 = 0
    public var uploadLimit: Int64 = 0
    public var globalRatio = ""
    public var freeSpace: Int64?
    public var dhtNodes: Int64 = 0
    public var peerConnections: Int64 = 0
    public var connectionStatus = ""
    public var usesAlternativeLimits = false
    public var isQueueingEnabled = false

    public init() {}

    mutating func apply(_ json: JSONObject) {
        for (key, v) in json {
            switch key {
            case "dl_info_speed": downloadSpeed = v.int ?? downloadSpeed
            case "up_info_speed": uploadSpeed = v.int ?? uploadSpeed
            case "dl_info_data": downloadedSession = v.int ?? downloadedSession
            case "up_info_data": uploadedSession = v.int ?? uploadedSession
            case "alltime_dl": downloadedAllTime = v.int ?? downloadedAllTime
            case "alltime_ul": uploadedAllTime = v.int ?? uploadedAllTime
            case "dl_rate_limit": downloadLimit = v.int ?? downloadLimit
            case "up_rate_limit": uploadLimit = v.int ?? uploadLimit
            case "global_ratio": globalRatio = v.string ?? v.double.map { Format.ratio($0) } ?? globalRatio
            case "free_space_on_disk": freeSpace = v.int
            case "dht_nodes": dhtNodes = v.int ?? dhtNodes
            case "total_peer_connections": peerConnections = v.int ?? peerConnections
            case "connection_status": connectionStatus = v.string ?? connectionStatus
            case "use_alt_speed_limits": usesAlternativeLimits = v.bool ?? usesAlternativeLimits
            case "queueing": isQueueingEnabled = v.bool ?? isQueueingEnabled
            default: break
            }
        }
    }
}

public struct TorrentProperties: Sendable, Hashable {
    public var comment: String
    public var createdBy: String
    public var createdOn: Date?
    public var lastSeenComplete: Date?
    public var pieceSize: Int64
    public var piecesHave: Int64
    public var pieceCount: Int64
    public var wasted: Int64
    public var connections: Int64
    public var averageDownloadSpeed: Int64
    public var averageUploadSpeed: Int64
    public var isPrivate: Bool?

    init(_ j: JSONObject) {
        comment = j["comment"]?.string ?? ""
        createdBy = j["created_by"]?.string ?? ""
        createdOn = j["creation_date"]?.date
        lastSeenComplete = j["last_seen"]?.date
        pieceSize = j["piece_size"]?.int ?? 0
        piecesHave = j["pieces_have"]?.int ?? 0
        pieceCount = j["pieces_num"]?.int ?? 0
        wasted = j["total_wasted"]?.int ?? 0
        connections = j["nb_connections"]?.int ?? 0
        averageDownloadSpeed = j["dl_speed_avg"]?.int ?? 0
        averageUploadSpeed = j["up_speed_avg"]?.int ?? 0
        isPrivate = j["private"]?.bool ?? j["is_private"]?.bool
    }
}

public enum FilePriority: Int, CaseIterable, Sendable, Identifiable {
    case skip = 0, normal = 1, high = 6, maximum = 7
    public var id: Int { rawValue }
    public var label: String {
        switch self {
        case .skip: "Don't download"
        case .normal: "Normal"
        case .high: "High"
        case .maximum: "Maximum"
        }
    }
}

public struct TorrentFile: Identifiable, Sendable, Hashable {
    public var index: Int
    public var id: Int { index }
    /// Path relative to the torrent's save folder, using "/" separators.
    public var path: String
    public var size: Int64
    public var progress: Double
    public var priority: FilePriority

    public var name: String { path.split(separator: "/").last.map(String.init) ?? path }
    public var folder: String { path.split(separator: "/").dropLast().joined(separator: "/") }

    init(_ j: JSONObject, position: Int) {
        index = j["index"]?.int.map(Int.init) ?? position
        path = j["name"]?.string ?? ""
        size = j["size"]?.int ?? 0
        progress = j["progress"]?.double ?? 0
        // 4 is a legacy spelling of "normal".
        priority = j["priority"]?.int.flatMap { FilePriority(rawValue: Int($0)) } ?? .normal
    }
}

public struct Tracker: Identifiable, Sendable, Hashable {
    public var url: String
    public var id: String { url }
    public var status: Int
    public var message: String
    public var seeds: Int64
    public var peers: Int64

    /// DHT, PeX and LSD are listed as pseudo-trackers such as "** [DHT] **".
    public var isBuiltIn: Bool { url.hasPrefix("**") }
    public var displayName: String {
        isBuiltIn ? url.trimmingCharacters(in: CharacterSet(charactersIn: "*[] ")) : url
    }
    public var hasProblem: Bool { status >= 4 }
    public var statusLabel: String {
        switch status {
        case 0: "Disabled"
        case 1: "Not contacted yet"
        case 2: "Working"
        case 3: "Updating"
        case 4: "Not working"
        case 5: "Tracker error"
        case 6: "Unreachable"
        default: "Unknown"
        }
    }

    init(_ j: JSONObject) {
        url = j["url"]?.string ?? ""
        status = j["status"]?.int.map(Int.init) ?? -1
        message = j["msg"]?.string ?? ""
        seeds = j["num_seeds"]?.int ?? -1
        peers = j["num_leeches"]?.int ?? -1
    }
}

public struct Peer: Identifiable, Sendable, Hashable {
    public var id: String
    public var address: String
    public var client: String
    public var country: String
    public var countryCode: String
    public var progress: Double
    public var downloadSpeed: Int64
    public var uploadSpeed: Int64

    init(id: String, _ j: JSONObject) {
        self.id = id
        address = j["ip"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? id
        client = j["client"]?.string ?? ""
        country = j["country"]?.string ?? ""
        countryCode = j["country_code"]?.string ?? ""
        progress = j["progress"]?.double ?? 0
        downloadSpeed = j["dl_speed"]?.int ?? 0
        uploadSpeed = j["up_speed"]?.int ?? 0
    }

    public var flag: String {
        let code = countryCode.uppercased().unicodeScalars
        guard code.count == 2, code.allSatisfy({ (65...90).contains($0.value) }) else { return "" }
        return String(String.UnicodeScalarView(code.compactMap { UnicodeScalar(127_397 + $0.value) }))
    }
}

public struct SearchPlugin: Identifiable, Sendable, Hashable {
    public var name: String
    public var fullName: String
    public var isEnabled: Bool
    public var id: String { name }

    init(_ j: JSONObject) {
        name = j["name"]?.string ?? ""
        fullName = j["fullName"]?.string ?? name
        isEnabled = j["enabled"]?.bool ?? false
    }
}

public struct SearchResult: Identifiable, Sendable, Hashable {
    /// Position in the server's result list, which only ever grows during a search.
    public var id: Int
    public var name: String
    public var size: Int64
    public var seeders: Int64
    public var leechers: Int64
    public var downloadURL: String
    public var descriptionURL: URL?
    public var site: String

    init(id: Int, _ j: JSONObject) {
        self.id = id
        name = j["fileName"]?.string ?? ""
        size = j["fileSize"]?.int ?? -1
        seeders = j["nbSeeders"]?.int ?? -1
        leechers = j["nbLeechers"]?.int ?? -1
        downloadURL = j["fileUrl"]?.string ?? ""
        // Plugin output is untrusted, so only ordinary web links are ever opened.
        descriptionURL = j["descrLink"]?.string.flatMap(URL.init(string:)).flatMap {
            ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil
        }
        site = j["engineFullName"]?.string ?? j["engineName"]?.string
            ?? URL(string: j["siteUrl"]?.string ?? "")?.host() ?? ""
    }
}

public struct SearchPage: Sendable {
    public var results: [SearchResult]
    public var isRunning: Bool
    public var total: Int
}

public struct AddTorrentOptions: Sendable, Hashable {
    public var savePath = ""
    public var category = ""
    public var tags: [String] = []
    public var startImmediately = true
    public var skipHashCheck = false
    public var sequential = false
    public var firstLastPiecePriority = false
    public init() {}
}

public struct ShareLimits: Sendable, Hashable {
    /// -2 follows the global setting, -1 means unlimited.
    public var ratio: Double
    public var seedingMinutes: Int64
    public var inactiveSeedingMinutes: Int64
    public init(ratio: Double = -2, seedingMinutes: Int64 = -2, inactiveSeedingMinutes: Int64 = -2) {
        self.ratio = ratio
        self.seedingMinutes = seedingMinutes
        self.inactiveSeedingMinutes = inactiveSeedingMinutes
    }
}

public enum QueueMove: String, Sendable {
    case top = "topPrio", up = "increasePrio", down = "decreasePrio", bottom = "bottomPrio"
}
