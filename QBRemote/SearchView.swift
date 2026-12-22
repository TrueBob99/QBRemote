import QBKit
import SwiftUI

/// Searches torrent sites through the search plugins installed on the server.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(TorrentStore.self) private var store
    @State private var text = ""
    /// The submitted query. A new ID restarts the search, even for the same words.
    @State private var submitted: Submission?
    /// The last search that ran to an end, so that returning to this tab doesn't repeat it.
    @State private var finished: Submission?
    @State private var results: [SearchResult] = []
    @State private var isRunning = false
    @State private var error: String?
    @State private var order = Order.seeders

    private struct Submission: Equatable {
        let id = UUID()
        let text: String
    }

    private enum Order: String, CaseIterable, Identifiable {
        case seeders = "Seeders", size = "Size", name = "Name"
        var id: String { rawValue }
    }

    private var sorted: [SearchResult] {
        switch order {
        case .seeders: results.sorted { ($0.seeders, $1.id) > ($1.seeders, $0.id) }
        case .size: results.sorted { ($0.size, $1.id) > ($1.size, $0.id) }
        case .name: results.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    var body: some View {
        NavigationStack {
            List(sorted) { result in
                Button { model.pendingAdd = AddRequest(links: result.downloadURL) } label: { row(result) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if let page = result.descriptionURL {
                            Link(destination: page) { Label("Open Web Page", systemImage: "safari") }
                        }
                    }
            }
            .listStyle(.plain)
            .overlay { placeholder }
            .navigationTitle("Search")
            .navigationSubtitle(results.isEmpty ? "" : "\(results.count) results")
            .toolbar {
                if isRunning { ToolbarItem(placement: .topBarTrailing) { ProgressView() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Sort By", systemImage: "arrow.up.arrow.down") {
                        Picker("Sort By", selection: $order) {
                            ForEach(Order.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                }
            }
            .searchable(text: $text, prompt: "Search torrent sites")
            .onSubmit(of: .search) {
                let query = text.trimmingCharacters(in: .whitespaces)
                if !query.isEmpty { submitted = Submission(text: query) }
            }
            .task(id: submitted) { await search() }
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        if results.isEmpty {
            if isRunning {
                ProgressView("Searching…")
            } else if let error {
                ContentUnavailableView("Search Unavailable", systemImage: "exclamationmark.magnifyingglass", description: Text(error))
            } else if let submitted {
                ContentUnavailableView.search(text: submitted.text)
            } else {
                ContentUnavailableView(
                    "Search for Torrents", systemImage: "magnifyingglass",
                    description: Text("Results come from the search plugins installed in qBittorrent."))
            }
        }
    }

    private func row(_ result: SearchResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(result.name).font(.subheadline.weight(.medium)).lineLimit(3)
            HStack {
                Text(result.size >= 0 ? Format.bytes(result.size) : "Size unknown")
                Label("\(max(0, result.seeders))", systemImage: "arrow.up").foregroundStyle(.green)
                    .accessibilityLabel("\(max(0, result.seeders)) seeders")
                Label("\(max(0, result.leechers))", systemImage: "arrow.down")
                    .accessibilityLabel("\(max(0, result.leechers)) downloaders")
                Spacer()
                Text(result.site).lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
    }

    private func search() async {
        guard let submitted, submitted != finished else { return }
        let client = store.client
        results = []
        error = nil
        isRunning = true
        var job: Int64?
        do {
            guard try await client.searchPlugins().contains(where: \.isEnabled) else {
                isRunning = false
                finished = submitted
                error = "No search plugins are enabled. Install some from the Search tab of qBittorrent's own interface."
                return
            }
            let id = try await client.startSearch(submitted.text)
            job = id
            while true {
                let page = try await client.searchResults(id, offset: results.count)
                try Task.checkCancellation()
                results += page.results
                if !page.isRunning, page.results.isEmpty || results.count >= page.total { break }
                try await Task.sleep(for: .seconds(1))
            }
        } catch let failure {
            if !Task.isCancelled { error = failure.localizedDescription }
        }
        if !Task.isCancelled { finished = submitted }
        // A newer search may already own the screen; only clean up this one's job.
        if self.submitted == submitted { isRunning = false }
        if let job { Task { try? await client.deleteSearch(job) } }
    }
}
