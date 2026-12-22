import QBKit
import SwiftUI

struct TorrentDetailView: View {
    @Environment(TorrentStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let hash: String
    @State private var page = Page.overview
    @State private var pending: TorrentPrompt?
    @State private var properties: TorrentProperties?
    @State private var files: [TorrentFile]?
    @State private var trackers: [Tracker]?
    @State private var peers: [Peer]?
    @State private var loadError: String?
    /// Bumped after an edit to reload the current page right away.
    @State private var reloads = 0

    private struct LoadKey: Equatable {
        let page: Page
        let reloads: Int
    }

    private enum Page: String, CaseIterable, Identifiable {
        case overview = "Overview", files = "Files", trackers = "Trackers", peers = "Peers"
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if let torrent = store.torrent(hash) {
                List {
                    Section {
                        TorrentRow(torrent: torrent)
                        Picker("Section", selection: $page) {
                            ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .listRowSeparator(.hidden)
                    }
                    switch page {
                    case .overview: OverviewSections(torrent: torrent, properties: properties)
                    case .files: FilesSections(hash: hash, files: files, error: loadError) { reloads += 1 }
                    case .trackers: TrackersSection(hash: hash, trackers: trackers, error: loadError) { reloads += 1 }
                    case .peers: PeersSection(peers: peers, error: loadError)
                    }
                }
                .task(id: LoadKey(page: page, reloads: reloads)) { await keepPageFresh() }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { startStopButton(torrent) }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Actions", systemImage: "ellipsis") { TorrentActions(hashes: [hash], pending: $pending) }
                    }
                }
            } else {
                ContentUnavailableView("Torrent Removed", systemImage: "trash")
            }
        }
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
        .torrentPrompts($pending) {
            if store.torrent(hash) == nil { dismiss() }
        }
    }

    private func keepPageFresh() async {
        let client = store.client
        loadError = nil
        while !Task.isCancelled {
            do {
                switch page {
                case .overview: properties = try await client.properties(hash)
                case .files: files = try await client.files(hash)
                case .trackers: trackers = try await client.trackers(hash)
                case .peers: peers = try await client.peers(hash)
                }
                loadError = nil
            } catch is CancellationError {
                return
            } catch {
                loadError = error.localizedDescription
            }
            try? await Task.sleep(for: .seconds(page == .overview ? 15 : 3))
        }
    }

    private func startStopButton(_ torrent: Torrent) -> some View {
        let stopped = torrent.state.isStopped
        return Button(stopped ? "Start" : "Stop", systemImage: stopped ? "play.fill" : "stop.fill") {
            Task { [hash] in
                await store.run { stopped ? try await $0.start([hash]) : try await $0.stop([hash]) }
            }
        }
    }
}

private struct OverviewSections: View {
    let torrent: Torrent
    let properties: TorrentProperties?

    var body: some View {
        if torrent.state.isErrored {
            Section {
                Label(
                    torrent.errorMessage.isEmpty ? "qBittorrent reports: \(torrent.state.label)" : torrent.errorMessage,
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.red)
            }
        }
        Section("Transfer") {
            row("Download speed", Format.speed(torrent.downloadSpeed))
            row("Upload speed", Format.speed(torrent.uploadSpeed))
            row("Time remaining", torrent.isComplete ? "Done" : Format.duration(torrent.eta))
            row("Downloaded", Format.bytes(torrent.downloaded))
            row("Uploaded", Format.bytes(torrent.uploaded))
            row("Ratio", Format.ratio(torrent.ratio))
            row("Seeds", "\(torrent.seeds) (\(max(0, torrent.seedsTotal)) total)")
            row("Peers", "\(torrent.peers) (\(max(0, torrent.peersTotal)) total)")
            if !torrent.isComplete, torrent.availability >= 0 {
                row("Availability", torrent.availability.formatted(.number.precision(.fractionLength(2))))
            }
            if torrent.downloadLimit > 0 { row("Download limit", Format.limit(torrent.downloadLimit)) }
            if torrent.uploadLimit > 0 { row("Upload limit", Format.limit(torrent.uploadLimit)) }
        }
        Section("Information") {
            row("Size", Format.bytes(torrent.totalSize > 0 ? torrent.totalSize : torrent.size))
            row("Category", torrent.category.isEmpty ? "None" : torrent.category)
            if !torrent.tags.isEmpty { row("Tags", torrent.tags.joined(separator: ", ")) }
            date("Added", torrent.addedOn)
            date("Completed", torrent.completedOn)
            date("Last active", torrent.lastActivity)
            row("Time active", Format.elapsed(torrent.timeActive))
            if torrent.seedingTime > 0 { row("Seeding time", Format.elapsed(torrent.seedingTime)) }
            stacked("Save path", torrent.savePath)
            stacked("Hash", torrent.hash)
        }
        if let properties {
            Section("Torrent") {
                if properties.pieceCount > 0 {
                    row("Pieces", "\(properties.pieceCount) × \(Format.bytes(properties.pieceSize))")
                }
                if let isPrivate = properties.isPrivate { row("Private", isPrivate ? "Yes" : "No") }
                if !properties.createdBy.isEmpty { row("Created with", properties.createdBy) }
                date("Created", properties.createdOn)
                if !properties.comment.isEmpty { stacked("Comment", properties.comment) }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).monospacedDigit() }
    }

    @ViewBuilder
    private func date(_ title: String, _ date: Date?) -> some View {
        if let date { row(title, date.formatted(date: .abbreviated, time: .shortened)) }
    }

    private func stacked(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Text(value).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }
}

/// Shows a list once loaded, and loading, empty and failure states until then.
private struct Loaded<Item, Content: View>: View {
    let items: [Item]?
    let error: String?
    let emptyText: String
    @ViewBuilder let content: ([Item]) -> Content

    var body: some View {
        if let items {
            if items.isEmpty { Text(emptyText).foregroundStyle(.secondary) } else { content(items) }
        } else if let error {
            Text(error).foregroundStyle(.secondary)
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }
}

private struct FilesSections: View {
    @Environment(TorrentStore.self) private var store
    let hash: String
    let files: [TorrentFile]?
    let error: String?
    let onChange: () -> Void

    var body: some View {
        Loaded(
            items: files, error: error, emptyText: "Files appear once the torrent's metadata has arrived."
        ) { files in
            let folders = Dictionary(grouping: files, by: \.folder)
            ForEach(folders.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { folder in
                let contents = folders[folder] ?? []
                Section {
                    ForEach(contents) { file in
                        Menu { priorityButtons([file]) } label: { FileRow(file: file) }
                            .buttonStyle(.plain)
                    }
                } header: {
                    HStack {
                        Text(folder.isEmpty ? "Files" : folder)
                        Spacer()
                        Menu("Priority") { priorityButtons(contents) }.font(.footnote)
                    }
                }
                .textCase(nil)
            }
        }
    }

    private func priorityButtons(_ files: [TorrentFile]) -> some View {
        let indexes = files.map(\.index)
        let current = Set(files.map(\.priority))
        return ForEach(FilePriority.allCases) { priority in
            Button {
                Task { [hash] in
                    await store.run { try await $0.setFilePriority(hash, files: indexes, priority) }
                    onChange()
                }
            } label: {
                if current == [priority] {
                    Label(priority.label, systemImage: "checkmark")
                } else {
                    Text(priority.label)
                }
            }
        }
    }
}

private struct FileRow: View {
    let file: TorrentFile

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(file.name)
                .font(.subheadline)
                .foregroundStyle(file.priority == .skip ? .secondary : .primary)
                .multilineTextAlignment(.leading)
            ProgressView(value: min(max(file.progress, 0), 1)).accessibilityHidden(true)
            HStack {
                Text("\(Format.percent(file.progress)) of \(Format.bytes(file.size))").monospacedDigit()
                Spacer()
                if file.priority != .normal { Text(file.priority.label) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Changes the download priority")
    }
}

private struct TrackersSection: View {
    @Environment(TorrentStore.self) private var store
    let hash: String
    let trackers: [Tracker]?
    let error: String?
    let onChange: () -> Void
    @State private var isAdding = false

    var body: some View {
        Section {
            Loaded(items: trackers, error: error, emptyText: "No trackers") { trackers in
                ForEach(trackers) { tracker in
                    row(tracker)
                        .deleteDisabled(tracker.isBuiltIn)
                }
                .onDelete { offsets in
                    let urls = offsets.map { trackers[$0].url }
                    Task { [hash] in
                        await store.run { client in
                            for url in urls { try await client.removeTracker(hash, url: url) }
                        }
                        onChange()
                    }
                }
            }
            Button("Add Trackers…", systemImage: "plus") { isAdding = true }
                .sheet(isPresented: $isAdding) { AddTrackersForm(hash: hash, onFinish: onChange) }
        }
    }

    private func row(_ tracker: Tracker) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tracker.displayName).font(.subheadline).lineLimit(2)
            HStack {
                Text(tracker.statusLabel).foregroundStyle(tracker.hasProblem ? Color.red : Color.secondary)
                Spacer()
                if tracker.seeds >= 0 || tracker.peers >= 0 {
                    Text("\(max(0, tracker.seeds)) seeds, \(max(0, tracker.peers)) peers").foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            if !tracker.message.isEmpty { Text(tracker.message).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

private struct AddTrackersForm: View {
    let hash: String
    let onFinish: () -> Void
    @State private var text = ""

    private var urls: [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        FormSheet("Add Trackers", saveTitle: "Add", canSave: !urls.isEmpty, onFinish: onFinish) {
            return { [hash, urls] client in try await client.addTrackers(hash, urls: urls) }
        } content: {
            TextField("One address per line", text: $text, axis: .vertical)
                .lineLimit(4...12)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
    }
}

private struct PeersSection: View {
    let peers: [Peer]?
    let error: String?

    var body: some View {
        Section {
            Loaded(items: peers, error: error, emptyText: "No connected peers") { peers in
                ForEach(peers) { peer in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            if !peer.flag.isEmpty { Text(peer.flag).accessibilityLabel(peer.country) }
                            Text(peer.address).font(.subheadline.monospaced()).lineLimit(1)
                            Spacer()
                            Text(Format.percent(peer.progress)).font(.caption).monospacedDigit()
                        }
                        HStack {
                            Text(peer.client).lineLimit(1)
                            Spacer()
                            Text("↓ \(Format.speed(peer.downloadSpeed))  ↑ \(Format.speed(peer.uploadSpeed))").monospacedDigit()
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
