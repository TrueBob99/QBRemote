import QBKit
import SwiftUI

struct TorrentListView: View {
    @Environment(AppModel.self) private var model
    @Environment(TorrentStore.self) private var store
    @AppStorage("sortKey") private var sortKey = SortKey.added
    @AppStorage("sortAscending") private var sortAscending = false
    @State private var query = TorrentQuery()
    @State private var selection: Set<String> = []
    @State private var editMode = EditMode.inactive
    @State private var pending: TorrentPrompt?

    var body: some View {
        NavigationStack {
            let torrents = visibleTorrents
            List(selection: $selection) {
                ConnectionBanner()
                ForEach(torrents) { torrent in
                    NavigationLink(value: torrent.hash) { TorrentRow(torrent: torrent) }
                        .contextMenu { TorrentActions(hashes: [torrent.hash], pending: $pending) }
                        .swipeActions(edge: .leading) { startStopButton(torrent) }
                        .swipeActions(edge: .trailing) {
                            // Not role: .destructive, which would remove the row before the person confirms.
                            Button("Remove", systemImage: "trash") { pending = TorrentPrompt(.remove, [torrent.hash]) }
                                .tint(.red)
                        }
                }
            }
            .listStyle(.plain)
            .overlay { emptyState(torrents) }
            .navigationTitle(editMode.isEditing ? "\(selection.count) Selected" : store.config.displayName)
            .navigationSubtitle(speeds)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { TorrentDetailView(hash: $0) }
            .searchable(text: $query.text, prompt: "Filter by name")
            .refreshable { try? await store.refresh() }
            .toolbar { toolbar(torrents) }
            .environment(\.editMode, $editMode)
            .torrentPrompts($pending) { endEditing() }
        }
    }

    private var visibleTorrents: [Torrent] {
        var q = query
        q.sort = sortKey
        q.ascending = sortAscending
        return q.run(on: store.data.torrents.values)
    }

    private var speeds: String {
        "↓ \(Format.speed(store.data.server.downloadSpeed))  ↑ \(Format.speed(store.data.server.uploadSpeed))"
    }

    private func endEditing() {
        withAnimation { editMode = .inactive }
        selection = []
    }

    private func startStopButton(_ torrent: Torrent) -> some View {
        let hashes: Set<String> = [torrent.hash]
        let stopped = torrent.state.isStopped
        return Button(stopped ? "Start" : "Stop", systemImage: stopped ? "play.fill" : "stop.fill") {
            Task { await store.run { stopped ? try await $0.start(hashes) : try await $0.stop(hashes) } }
        }
        .tint(stopped ? .green : .orange)
    }

    @ViewBuilder
    private func emptyState(_ torrents: [Torrent]) -> some View {
        if torrents.isEmpty {
            if store.phase == .connecting {
                ProgressView("Connecting…")
            } else if !query.text.isEmpty {
                ContentUnavailableView.search(text: query.text)
            } else if query.hasFilters {
                ContentUnavailableView {
                    Label("No Matching Torrents", systemImage: "line.3.horizontal.decrease")
                } actions: {
                    Button("Clear Filters") { query = TorrentQuery() }
                }
            } else if store.phase == .online {
                ContentUnavailableView {
                    Label("No Torrents", systemImage: "tray")
                } actions: {
                    Button("Add Torrent") { model.pendingAdd = AddRequest() }
                }
            }
        }
    }

    @ToolbarContentBuilder
    private func toolbar(_ torrents: [Torrent]) -> some ToolbarContent {
        if editMode.isEditing {
            ToolbarItem(placement: .topBarLeading) {
                Button(selection.count == torrents.count ? "Deselect All" : "Select All") {
                    selection = selection.count == torrents.count ? [] : Set(torrents.map(\.hash))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Actions", systemImage: "ellipsis") { TorrentActions(hashes: selection, pending: $pending) }
                    .disabled(selection.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done", systemImage: "checkmark") { endEditing() }
            }
        } else {
            ToolbarItem(placement: .topBarLeading) { filterMenu }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Select", systemImage: "checkmark.circle") { withAnimation { editMode = .active } }
                    sortMenu
                    if model.servers.servers.count > 1 { serverPicker }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add Torrent", systemImage: "plus") { model.pendingAdd = AddRequest() }
            }
        }
    }

    private var filterMenu: some View {
        Menu("Filter", systemImage: query.hasFilters
            ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease") {
            Picker("Status", selection: $query.status) {
                ForEach(StatusFilter.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Category", selection: $query.category) {
                Text("Any").tag(String?.none)
                Text("Uncategorized").tag(String?.some(""))
                ForEach(store.data.categories.keys.sorted(), id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .pickerStyle(.menu)
            if !store.data.tags.isEmpty {
                Picker("Tag", selection: $query.tag) {
                    Text("Any").tag(String?.none)
                    ForEach(store.data.tags.sorted(), id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .pickerStyle(.menu)
            }
            if query.hasFilters {
                Button("Clear Filters", systemImage: "xmark") { query = TorrentQuery() }
            }
        }
    }

    private var sortMenu: some View {
        Menu("Sort By", systemImage: "arrow.up.arrow.down") {
            Picker("Sort By", selection: Binding(get: { sortKey }, set: { key in
                sortKey = key
                sortAscending = key.defaultAscending
            })) {
                ForEach(SortKey.allCases) { Text($0.label).tag($0) }
            }
            Picker("Order", selection: $sortAscending) {
                Text("Ascending").tag(true)
                Text("Descending").tag(false)
            }
        }
    }

    private var serverPicker: some View {
        Menu("Server", systemImage: "server.rack") {
            ForEach(model.servers.servers) { server in
                Button {
                    model.select(server.id)
                } label: {
                    if server.id == model.servers.selectedID {
                        Label(server.displayName, systemImage: "checkmark")
                    } else {
                        Text(server.displayName)
                    }
                }
            }
        }
    }
}

struct TorrentRow: View {
    let torrent: Torrent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: torrent.state.symbol)
                    .foregroundStyle(torrent.state.color)
                    .accessibilityHidden(true)
                Text(torrent.name).font(.subheadline.weight(.medium)).lineLimit(2)
            }
            ProgressView(value: min(max(torrent.progress, 0), 1))
                .tint(torrent.state.color)
                .accessibilityHidden(true)
            HStack {
                Text(leading)
                Spacer()
                Text(trailing)
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var leading: String {
        let size = torrent.isComplete
            ? Format.bytes(torrent.size)
            : "\(Format.percent(torrent.progress)) of \(Format.bytes(torrent.size))"
        return "\(torrent.state.label) · \(size)"
    }

    private var trailing: String {
        var parts: [String] = []
        if torrent.downloadSpeed > 0 { parts.append("↓ \(Format.speed(torrent.downloadSpeed))") }
        if torrent.uploadSpeed > 0 { parts.append("↑ \(Format.speed(torrent.uploadSpeed))") }
        if !torrent.isComplete, torrent.downloadSpeed > 0 { parts.append(Format.duration(torrent.eta)) }
        if parts.isEmpty { parts.append("Ratio \(Format.ratio(torrent.ratio))") }
        return parts.joined(separator: "  ")
    }
}
