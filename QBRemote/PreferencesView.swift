import QBKit
import SwiftUI

/// Edits the commonly changed subset of qBittorrent's own preferences.
struct PreferencesView: View {
    @Environment(TorrentStore.self) private var store
    @State private var original: JSONObject?
    @State private var changes: JSONObject = [:]
    /// What is typed in each numeric field, which may not be a valid number yet.
    @State private var drafts: [String: String] = [:]
    @State private var loadError: String?
    @State private var isSaving = false

    private enum Kind { case toggle, text, number(ClosedRange<Int64>), speed }

    private struct Item: Identifiable {
        let key: String
        let label: String
        let kind: Kind
        var id: String { key }
        init(_ key: String, _ label: String, _ kind: Kind) { (self.key, self.label, self.kind) = (key, label, kind) }
    }

    private static let groups: [(title: String, items: [Item])] = [
        ("Downloads", [
            Item("save_path", "Default folder", .text),
            Item("temp_path_enabled", "Keep incomplete files separately", .toggle),
            Item("temp_path", "Incomplete folder", .text),
            // Renamed in qBittorrent 5.0; only the one the server knows is shown.
            Item("add_stopped_enabled", "Add torrents stopped", .toggle),
            Item("start_paused_enabled", "Add torrents stopped", .toggle),
            Item("auto_tmm_enabled", "Automatic management by default", .toggle),
            Item("preallocate_all", "Reserve disk space up front", .toggle),
            Item("incomplete_files_ext", "Add .!qB to incomplete files", .toggle),
        ]),
        ("Queue", [
            Item("queueing_enabled", "Limit active torrents", .toggle),
            Item("max_active_downloads", "Active downloads", .number(-1...9999)),
            Item("max_active_uploads", "Active uploads", .number(-1...9999)),
            Item("max_active_torrents", "Active torrents", .number(-1...9999)),
        ]),
        ("Alternative Speed Limits", [
            Item("alt_dl_limit", "Download", .speed),
            Item("alt_up_limit", "Upload", .speed),
            Item("scheduler_enabled", "Use on a schedule", .toggle),
        ]),
        ("Connection", [
            Item("listen_port", "Incoming port", .number(0...65535)),
            Item("upnp", "UPnP / NAT-PMP port forwarding", .toggle),
            Item("max_connec", "Maximum connections", .number(-1...100_000)),
            Item("max_connec_per_torrent", "Maximum per torrent", .number(-1...100_000)),
        ]),
        ("Privacy and Discovery", [
            Item("dht", "DHT", .toggle),
            Item("pex", "Peer exchange", .toggle),
            Item("lsd", "Local peer discovery", .toggle),
            Item("anonymous_mode", "Anonymous mode", .toggle),
        ]),
    ]

    var body: some View {
        Form {
            if let original {
                ForEach(Self.groups, id: \.title) { group in
                    let items = group.items.filter { original[$0.key] != nil }
                    if !items.isEmpty {
                        Section(group.title) { ForEach(items) { field($0) } }
                    }
                }
            }
        }
        .overlay {
            if let loadError {
                ContentUnavailableView("Couldn't Load Preferences", systemImage: "exclamationmark.triangle", description: Text(loadError))
            } else if original == nil {
                ProgressView()
            }
        }
        .navigationTitle("Preferences")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(changes.isEmpty || isSaving || hasInvalidDraft)
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private func field(_ item: Item) -> some View {
        switch item.kind {
        case .toggle:
            Toggle(item.label, isOn: Binding(
                get: { value(item.key)?.bool ?? false }, set: { set(item.key, .bool($0)) }))
        case .text:
            VStack(alignment: .leading, spacing: 4) {
                Text(item.label).font(.caption).foregroundStyle(.secondary)
                TextField(item.label, text: Binding(
                    get: { value(item.key)?.string ?? "" }, set: { set(item.key, .string($0)) }))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        case .number:
            LabeledContent(item.label) {
                TextField(item.label, text: draft(item))
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(parse(item) == nil ? .red : .primary)
            }
        case .speed:
            SpeedField(title: item.label, text: draft(item))
        }
    }

    private func value(_ key: String) -> JSONValue? { changes[key] ?? original?[key] }

    /// Records a change, or forgets it if the value is back to what the server has.
    private func set(_ key: String, _ value: JSONValue) {
        changes[key] = value == original?[key] ? nil : value
    }

    private func draft(_ item: Item) -> Binding<String> {
        Binding(
            get: { drafts[item.key] ?? storedText(item) },
            set: { text in
                drafts[item.key] = text
                if text == storedText(item) {
                    changes[item.key] = nil
                } else if let number = parse(item) {
                    set(item.key, .int(number))
                }
            })
    }

    private func storedText(_ item: Item) -> String {
        let number = original?[item.key]?.int ?? 0
        if case .speed = item.kind { return SpeedField.text(for: number) }
        return String(number)
    }

    private func parse(_ item: Item) -> Int64? {
        let text = drafts[item.key] ?? storedText(item)
        switch item.kind {
        case .number(let range): return Int64(text).flatMap { range.contains($0) ? $0 : nil }
        case .speed: return SpeedField.bytes(from: text)
        case .toggle, .text: return 0
        }
    }

    private var hasInvalidDraft: Bool {
        Self.groups.flatMap(\.items).contains { drafts[$0.key] != nil && parse($0) == nil }
    }

    private func load() async {
        guard original == nil else { return }
        do {
            original = try await store.client.preferences()
            loadError = nil
        } catch is CancellationError {
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func save() {
        let pending = changes
        isSaving = true
        Task {
            defer { isSaving = false }
            guard await store.run({ try await $0.setPreferences(pending) }) else { return }
            // Read back, since the server may adjust what it was given.
            changes = [:]
            drafts = [:]
            original = nil
            await load()
        }
    }
}
