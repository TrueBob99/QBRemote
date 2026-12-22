import Foundation

public enum TorrentState: String, Sendable, Hashable {
    case error, missingFiles
    case uploading, stoppedUP, queuedUP, stalledUP, checkingUP, forcedUP
    case allocating, downloading, metaDL, forcedMetaDL, stoppedDL, queuedDL, stalledDL, checkingDL, forcedDL
    case checkingResumeData, moving, unknown

    public init(api: String) {
        switch api {
        // qBittorrent 4.x called "stopped" torrents "paused".
        case "pausedUP": self = .stoppedUP
        case "pausedDL": self = .stoppedDL
        default: self = TorrentState(rawValue: api) ?? .unknown
        }
    }

    public var isStopped: Bool { self == .stoppedUP || self == .stoppedDL }
    public var isErrored: Bool { self == .error || self == .missingFiles }
    public var isQueued: Bool { self == .queuedUP || self == .queuedDL }
    public var isStalled: Bool { self == .stalledUP || self == .stalledDL }
    public var isChecking: Bool { self == .checkingUP || self == .checkingDL || self == .checkingResumeData }
    public var isMetadata: Bool { self == .metaDL || self == .forcedMetaDL }

    public var isDownloading: Bool {
        switch self {
        case .allocating, .downloading, .metaDL, .forcedMetaDL, .stoppedDL, .queuedDL, .stalledDL, .checkingDL, .forcedDL: true
        default: false
        }
    }

    public var isSeeding: Bool {
        switch self {
        case .uploading, .queuedUP, .stalledUP, .checkingUP, .forcedUP: true
        default: false
        }
    }

    public var label: String {
        switch self {
        case .error: "Error"
        case .missingFiles: "Missing files"
        case .uploading: "Seeding"
        case .stoppedUP: "Completed"
        case .queuedUP, .queuedDL: "Queued"
        case .stalledUP: "Seeding (idle)"
        case .checkingUP, .checkingDL: "Checking"
        case .forcedUP: "Seeding (forced)"
        case .allocating: "Allocating"
        case .downloading: "Downloading"
        case .metaDL, .forcedMetaDL: "Fetching metadata"
        case .stoppedDL: "Stopped"
        case .stalledDL: "Stalled"
        case .forcedDL: "Downloading (forced)"
        case .checkingResumeData: "Checking resume data"
        case .moving: "Moving"
        case .unknown: "Unknown"
        }
    }
}

public struct Torrent: Identifiable, Sendable, Hashable {
    public let hash: String
    public var id: String { hash }

    public var name = ""
    public var state = TorrentState.unknown
    public var errorMessage = ""
    public var progress = 0.0
    public var size: Int64 = 0
    public var totalSize: Int64 = 0
    public var amountLeft: Int64 = 0
    public var downloaded: Int64 = 0
    public var uploaded: Int64 = 0
    public var downloadSpeed: Int64 = 0
    public var uploadSpeed: Int64 = 0
    public var downloadLimit: Int64 = 0
    public var uploadLimit: Int64 = 0
    public var eta: Int64 = Torrent.infiniteETA
    public var ratio = 0.0
    public var availability = 0.0
    /// 1-based queue position; 0 when queueing is off or the torrent is not queued.
    public var queuePosition: Int64 = 0
    public var seeds: Int64 = 0
    public var seedsTotal: Int64 = 0
    public var peers: Int64 = 0
    public var peersTotal: Int64 = 0
    public var category = ""
    public var tags: [String] = []
    public var tracker = ""
    public var magnetURI = ""
    public var savePath = ""
    public var contentPath = ""
    public var addedOn: Date?
    public var completedOn: Date?
    public var lastActivity: Date?
    public var timeActive: Int64 = 0
    public var seedingTime: Int64 = 0
    public var ratioLimit = -2.0
    public var seedingTimeLimit: Int64 = -2
    public var inactiveSeedingTimeLimit: Int64 = -2
    public var isSequential = false
    public var isFirstLastPiecePriority = false
    public var isForceStart = false
    public var isSuperSeeding = false
    public var isAutoManaged = false

    /// The value qBittorrent sends when it cannot estimate a time.
    public static let infiniteETA: Int64 = 8_640_000

    public init(hash: String) { self.hash = hash }

    public init(hash: String, json: JSONObject) {
        self.init(hash: hash)
        apply(json)
    }

    /// Merges a partial update from `sync/maindata`; only fields present in `json` change.
    public mutating func apply(_ json: JSONObject) {
        for (key, v) in json {
            switch key {
            case "name": name = v.string ?? name
            case "state": state = v.string.map(TorrentState.init(api:)) ?? state
            case "error": errorMessage = v.string ?? errorMessage
            case "progress": progress = v.double ?? progress
            case "size": size = v.int ?? size
            case "total_size": totalSize = v.int ?? totalSize
            case "amount_left": amountLeft = v.int ?? amountLeft
            case "downloaded": downloaded = v.int ?? downloaded
            case "uploaded": uploaded = v.int ?? uploaded
            case "dlspeed": downloadSpeed = v.int ?? downloadSpeed
            case "upspeed": uploadSpeed = v.int ?? uploadSpeed
            case "dl_limit": downloadLimit = v.int ?? downloadLimit
            case "up_limit": uploadLimit = v.int ?? uploadLimit
            case "eta": eta = v.int ?? eta
            case "ratio": ratio = v.double ?? ratio
            case "availability": availability = v.double ?? availability
            case "priority": queuePosition = v.int ?? queuePosition
            case "num_seeds": seeds = v.int ?? seeds
            case "num_complete": seedsTotal = v.int ?? seedsTotal
            case "num_leechs": peers = v.int ?? peers
            case "num_incomplete": peersTotal = v.int ?? peersTotal
            case "category": category = v.string ?? category
            case "tags":
                tags = (v.string ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            case "tracker": tracker = v.string ?? tracker
            case "magnet_uri": magnetURI = v.string ?? magnetURI
            case "save_path": savePath = v.string ?? savePath
            case "content_path": contentPath = v.string ?? contentPath
            case "added_on": addedOn = v.date
            case "completion_on": completedOn = v.date
            case "last_activity": lastActivity = v.date
            case "time_active": timeActive = v.int ?? timeActive
            case "seeding_time": seedingTime = v.int ?? seedingTime
            case "ratio_limit": ratioLimit = v.double ?? ratioLimit
            case "seeding_time_limit": seedingTimeLimit = v.int ?? seedingTimeLimit
            case "inactive_seeding_time_limit": inactiveSeedingTimeLimit = v.int ?? inactiveSeedingTimeLimit
            case "seq_dl": isSequential = v.bool ?? isSequential
            case "f_l_piece_prio": isFirstLastPiecePriority = v.bool ?? isFirstLastPiecePriority
            case "force_start": isForceStart = v.bool ?? isForceStart
            case "super_seeding": isSuperSeeding = v.bool ?? isSuperSeeding
            case "auto_tmm": isAutoManaged = v.bool ?? isAutoManaged
            default: break
            }
        }
    }

    public var isComplete: Bool { progress >= 1 }
    public var isActive: Bool { downloadSpeed > 0 || uploadSpeed > 0 }
}
