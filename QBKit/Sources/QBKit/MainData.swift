import Foundation

/// The client's copy of the server state, kept current by applying `sync/maindata` deltas.
public struct MainData: Sendable {
    public private(set) var rid: Int64 = 0
    public private(set) var torrents: [String: Torrent] = [:]
    /// Category name to save path.
    public private(set) var categories: [String: String] = [:]
    public private(set) var tags: Set<String> = []
    public private(set) var server = ServerState()

    public init() {}

    public mutating func apply(_ json: JSONObject) {
        if json["full_update"]?.bool == true { self = MainData() }
        rid = json["rid"]?.int ?? rid

        for (hash, value) in json["torrents"]?.object ?? [:] {
            guard let fields = value.object else { continue }
            torrents[hash, default: Torrent(hash: hash)].apply(fields)
        }
        for hash in json["torrents_removed"]?.array ?? [] {
            if let hash = hash.string { torrents[hash] = nil }
        }
        for (name, value) in json["categories"]?.object ?? [:] {
            categories[name] = value.object?["savePath"]?.string ?? categories[name] ?? ""
        }
        for name in json["categories_removed"]?.array ?? [] {
            if let name = name.string { categories[name] = nil }
        }
        tags.formUnion((json["tags"]?.array ?? []).compactMap(\.string))
        tags.subtract((json["tags_removed"]?.array ?? []).compactMap(\.string))
        if let state = json["server_state"]?.object { server.apply(state) }
    }
}
