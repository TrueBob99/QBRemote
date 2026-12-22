import Foundation

public enum StatusFilter: String, CaseIterable, Identifiable, Sendable {
    case all, downloading, seeding, completed, active, stalled, stopped, checking, errored
    public var id: String { rawValue }

    public var label: String { self == .errored ? "Errors" : rawValue.capitalized }

    public var symbol: String {
        switch self {
        case .all: "tray.full"
        case .downloading: "arrow.down.circle"
        case .seeding: "arrow.up.circle"
        case .completed: "checkmark.circle"
        case .active: "bolt.circle"
        case .stalled: "hourglass"
        case .stopped: "stop.circle"
        case .checking: "magnifyingglass.circle"
        case .errored: "exclamationmark.triangle"
        }
    }

    public func matches(_ t: Torrent) -> Bool {
        switch self {
        case .all: true
        case .downloading: t.state.isDownloading
        case .seeding: t.state.isSeeding
        case .completed: t.isComplete
        case .active: t.isActive
        case .stalled: t.state.isStalled
        case .stopped: t.state.isStopped
        case .checking: t.state.isChecking
        case .errored: t.state.isErrored
        }
    }
}

public enum SortKey: String, CaseIterable, Identifiable, Sendable {
    case added, name, progress, size, downloadSpeed, uploadSpeed, ratio, eta, queue
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .added: "Date added"
        case .name: "Name"
        case .progress: "Progress"
        case .size: "Size"
        case .downloadSpeed: "Download speed"
        case .uploadSpeed: "Upload speed"
        case .ratio: "Ratio"
        case .eta: "Time remaining"
        case .queue: "Queue position"
        }
    }
    /// The direction people usually want first for this key.
    public var defaultAscending: Bool { self == .name || self == .eta || self == .queue }
}

public struct TorrentQuery: Sendable, Hashable {
    public var text = ""
    public var status = StatusFilter.all
    /// `nil` is any category; an empty string is "uncategorized".
    public var category: String?
    public var tag: String?
    public var sort = SortKey.added
    public var ascending = false

    public init() {}

    public var hasFilters: Bool { status != .all || category != nil || tag != nil }

    public func run(on torrents: some Sequence<Torrent>) -> [Torrent] {
        let words = text.split(separator: " ").map(String.init)
        return torrents.filter { t in
            status.matches(t)
                && (category == nil || t.category == category)
                && (tag == nil || t.tags.contains(tag!))
                && words.allSatisfy { t.name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
        .sorted(by: precedes)
    }

    private func precedes(_ a: Torrent, _ b: Torrent) -> Bool {
        let order: ComparisonResult = switch sort {
        case .added: compare(a.addedOn ?? .distantPast, b.addedOn ?? .distantPast)
        case .name: a.name.localizedStandardCompare(b.name)
        case .progress: compare(a.progress, b.progress)
        case .size: compare(a.size, b.size)
        case .downloadSpeed: compare(a.downloadSpeed, b.downloadSpeed)
        case .uploadSpeed: compare(a.uploadSpeed, b.uploadSpeed)
        case .ratio: compare(a.ratio, b.ratio)
        case .eta: compare(a.eta, b.eta)
        // Torrents outside the queue report 0 and belong after queued ones.
        case .queue: compare(a.queuePosition > 0 ? a.queuePosition : .max, b.queuePosition > 0 ? b.queuePosition : .max)
        }
        // The hash tiebreak keeps equal rows from swapping places on every refresh.
        if order == .orderedSame { return a.hash < b.hash }
        return (order == .orderedAscending) == ascending
    }

    private func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : (a == b ? .orderedSame : .orderedDescending)
    }
}
