import QBKit
import SwiftUI
import UIKit

/// A follow-up question an action needs answered before it runs.
struct TorrentPrompt: Identifiable {
    enum Kind { case remove, category, tags, location, limits, rename }
    let id = UUID()
    let kind: Kind
    let hashes: Set<String>
    init(_ kind: Kind, _ hashes: Set<String>) { (self.kind, self.hashes) = (kind, hashes) }
}

/// The menu contents shared by rows, multi-select and the detail screen.
struct TorrentActions: View {
    @Environment(TorrentStore.self) private var store
    let hashes: Set<String>
    @Binding var pending: TorrentPrompt?

    private var torrents: [Torrent] { hashes.compactMap { store.torrent($0) } }

    var body: some View {
        let torrents = torrents
        if torrents.contains(where: { $0.state.isStopped || $0.state.isErrored }) {
            action("Start", "play") { try await $0.start($1) }
        }
        if torrents.contains(where: { !$0.state.isStopped }) {
            action("Stop", "stop") { try await $0.stop($1) }
        }
        toggle("Force Start", "bolt", isOn: torrents.allSatisfy(\.isForceStart)) { try await $0.setForceStart($1, $2) }
        Divider()
        prompt("Category…", "folder", .category)
        prompt("Tags…", "tag", .tags)
        prompt("Limits…", "speedometer", .limits)
        prompt("Move Files…", "externaldrive", .location)
        if hashes.count == 1 { prompt("Rename…", "pencil", .rename) }
        Menu("More", systemImage: "ellipsis.circle") {
            action("Recheck", "checkmark.shield") { try await $0.recheck($1) }
            action("Reannounce", "megaphone") { try await $0.reannounce($1) }
            toggle("Automatic Management", "wand.and.stars", isOn: torrents.allSatisfy(\.isAutoManaged)) {
                try await $0.setAutoManaged($1, $2)
            }
            toggle("Super Seeding", "leaf", isOn: torrents.allSatisfy(\.isSuperSeeding)) {
                try await $0.setSuperSeeding($1, $2)
            }
            // The API can only flip these two, so they are offered one torrent at a time.
            if torrents.count == 1, let torrent = torrents.first {
                toggle("Download in Order", "list.number", isOn: torrent.isSequential) { client, hashes, _ in
                    try await client.toggleSequential(hashes)
                }
                toggle("First and Last Pieces First", "arrow.left.and.right", isOn: torrent.isFirstLastPiecePriority) {
                    client, hashes, _ in try await client.toggleFirstLastPiecePriority(hashes)
                }
            }
        }
        if store.data.server.isQueueingEnabled {
            Menu("Queue", systemImage: "list.bullet") {
                action("Move to Top", "arrow.up.to.line") { try await $0.moveInQueue($1, .top) }
                action("Move Up", "arrow.up") { try await $0.moveInQueue($1, .up) }
                action("Move Down", "arrow.down") { try await $0.moveInQueue($1, .down) }
                action("Move to Bottom", "arrow.down.to.line") { try await $0.moveInQueue($1, .bottom) }
            }
        }
        if torrents.count == 1, let magnet = torrents.first?.magnetURI, !magnet.isEmpty {
            Button("Copy Magnet Link", systemImage: "link") { UIPasteboard.general.string = magnet }
        }
        Divider()
        Button("Remove…", systemImage: "trash", role: .destructive) { pending = TorrentPrompt(.remove, hashes) }
    }

    private func prompt(_ title: String, _ symbol: String, _ kind: TorrentPrompt.Kind) -> some View {
        Button(title, systemImage: symbol) { pending = TorrentPrompt(kind, hashes) }
    }

    private func action(
        _ title: String, _ symbol: String, _ work: @escaping @Sendable (QBClient, Set<String>) async throws -> Void
    ) -> some View {
        let hashes = hashes
        return Button(title, systemImage: symbol) {
            Task { await store.run { try await work($0, hashes) } }
        }
    }

    private func toggle(
        _ title: String, _ symbol: String, isOn: Bool,
        _ work: @escaping @Sendable (QBClient, Set<String>, Bool) async throws -> Void
    ) -> some View {
        let hashes = hashes
        return Toggle(title, systemImage: symbol, isOn: Binding(get: { isOn }, set: { on in
            Task { await store.run { try await work($0, hashes, on) } }
        }))
    }
}

extension View {
    func torrentPrompts(_ pending: Binding<TorrentPrompt?>, onFinish: @escaping () -> Void = {}) -> some View {
        modifier(TorrentPrompts(pending: pending, onFinish: onFinish))
    }
}

private struct TorrentPrompts: ViewModifier {
    @Environment(TorrentStore.self) private var store
    @Binding var pending: TorrentPrompt?
    let onFinish: () -> Void

    func body(content: Content) -> some View {
        content
            .alert(removeTitle, isPresented: removal, presenting: pending) { prompt in
                Button("Remove, Keep Files") { remove(prompt.hashes, deleteFiles: false) }
                Button("Remove and Delete Files", role: .destructive) { remove(prompt.hashes, deleteFiles: true) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Deleting files erases the downloaded data from the server and can't be undone.")
            }
            .sheet(item: sheet) { prompt in
                switch prompt.kind {
                case .category: CategoryPicker(hashes: prompt.hashes, onFinish: onFinish)
                case .tags: TagPicker(hashes: prompt.hashes, onFinish: onFinish)
                case .limits: LimitsForm(hashes: prompt.hashes, torrent: first(prompt), onFinish: onFinish)
                case .location: LocationForm(hashes: prompt.hashes, torrent: first(prompt), onFinish: onFinish)
                case .rename: RenameForm(torrent: first(prompt), onFinish: onFinish)
                case .remove: EmptyView()
                }
            }
    }

    private func first(_ prompt: TorrentPrompt) -> Torrent? { prompt.hashes.first.flatMap { store.torrent($0) } }

    private var removal: Binding<Bool> {
        Binding(get: { pending?.kind == .remove }, set: { if !$0, pending?.kind == .remove { pending = nil } })
    }

    private var sheet: Binding<TorrentPrompt?> {
        Binding(get: { pending?.kind == .remove ? nil : pending }, set: { pending = $0 })
    }

    private var removeTitle: String {
        guard let pending else { return "Remove?" }
        if pending.hashes.count == 1, let name = first(pending)?.name { return "Remove “\(name)”?" }
        return "Remove \(pending.hashes.count) Torrents?"
    }

    private func remove(_ hashes: Set<String>, deleteFiles: Bool) {
        Task {
            if await store.run({ try await $0.delete(hashes, deleteFiles: deleteFiles) }) { onFinish() }
        }
    }
}

/// A sheet with Cancel and Save that stays open if saving fails.
struct FormSheet<Content: View>: View {
    @Environment(TorrentStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let title: String
    let saveTitle: String
    let canSave: Bool
    let onFinish: () -> Void
    let work: () -> @Sendable (QBClient) async throws -> Void
    let content: Content
    @State private var isSaving = false
    @State private var error: String?

    /// `work` runs when Save is tapped and captures the form's values into the request.
    init(
        _ title: String, saveTitle: String = "Save", canSave: Bool = true, onFinish: @escaping () -> Void = {},
        work: @escaping () -> @Sendable (QBClient) async throws -> Void, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.saveTitle = saveTitle
        self.canSave = canSave
        self.onFinish = onFinish
        self.work = work
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            Form { content }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(saveTitle) { save() }.disabled(!canSave || isSaving)
                    }
                }
                .alert("Something went wrong", isPresented: $error.isPresent) {
                    Button("OK") {}
                } message: {
                    Text(error ?? "")
                }
        }
        .interactiveDismissDisabled(isSaving)
    }

    private func save() {
        let request = work()
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await store.perform(request)
                dismiss()
                onFinish()
            } catch let failure {
                error = failure.localizedDescription
            }
        }
    }
}

private struct CategoryPicker: View {
    @Environment(TorrentStore.self) private var store
    let hashes: Set<String>
    let onFinish: () -> Void
    @State private var choice = ""
    @State private var newName = ""

    var body: some View {
        FormSheet("Category", onFinish: onFinish) {
            let name = newName.trimmingCharacters(in: .whitespaces)
            let isNew = !name.isEmpty && store.data.categories[name] == nil
            let category = name.isEmpty ? choice : name
            return { [hashes] client in
                if isNew { try await client.createCategory(name, savePath: "") }
                try await client.setCategory(hashes, category)
            }
        } content: {
            Picker("Category", selection: $choice) {
                Text("None").tag("")
                ForEach(store.data.categories.keys.sorted(), id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.inline)
            .disabled(!newName.isEmpty)
            Section("New Category") { TextField("Name", text: $newName) }
        }
        .onAppear {
            let current = Set(hashes.compactMap { store.torrent($0)?.category })
            if current.count == 1, let only = current.first { choice = only }
        }
    }
}

private struct TagPicker: View {
    @Environment(TorrentStore.self) private var store
    let hashes: Set<String>
    let onFinish: () -> Void
    @State private var original: Set<String> = []
    @State private var chosen: Set<String> = []
    @State private var newTags = ""

    var body: some View {
        FormSheet("Tags", onFinish: onFinish) {
            let added = Array(chosen.subtracting(original)) + splitTags(newTags)
            let removed = Array(original.subtracting(chosen))
            return { [hashes] client in
                if !added.isEmpty { try await client.addTags(hashes, added) }
                try await client.removeTags(hashes, removed)
            }
        } content: {
            if !store.data.tags.isEmpty {
                Section { TagToggles(tags: store.data.tags, chosen: $chosen) }
            }
            Section("New Tags") { TextField("Separate with commas", text: $newTags) }
        }
        .onAppear {
            // With several torrents, only tags they all share start out on.
            let sets = hashes.compactMap { store.torrent($0).map { Set($0.tags) } }
            original = sets.dropFirst().reduce(sets.first ?? []) { $0.intersection($1) }
            chosen = original
        }
    }
}

func splitTags(_ text: String) -> [String] {
    text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

struct TagToggles: View {
    let tags: Set<String>
    @Binding var chosen: Set<String>

    var body: some View {
        ForEach(tags.sorted(), id: \.self) { tag in
            Toggle(tag, isOn: Binding(
                get: { chosen.contains(tag) },
                set: { if $0 { chosen.insert(tag) } else { chosen.remove(tag) } }))
        }
    }
}

/// Edits a speed in KiB/s as text; blank or 0 means unlimited.
struct SpeedField: View {
    let title: String
    @Binding var text: String

    var body: some View {
        LabeledContent(title) {
            HStack {
                TextField("Unlimited", text: $text)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                Text("KiB/s").foregroundStyle(.secondary)
            }
        }
    }

    static func text(for bytes: Int64) -> String { bytes > 0 ? String(max(1, bytes / 1024)) : "" }
    /// Nil when the text isn't a usable number.
    static func bytes(from text: String) -> Int64? {
        if text.isEmpty { return 0 }
        guard let value = Int64(text), (0...2_000_000).contains(value) else { return nil }
        return value * 1024
    }
}

private struct LimitsForm: View {
    let hashes: Set<String>
    let torrent: Torrent?
    let onFinish: () -> Void
    @State private var download = ""
    @State private var upload = ""
    @State private var mode = ShareMode.global
    @State private var ratio = ""
    @State private var minutes = ""

    private enum ShareMode: String, CaseIterable, Identifiable {
        case global = "Use global limits", unlimited = "Seed forever", custom = "Custom"
        var id: String { rawValue }
    }

    private var speeds: (Int64, Int64)? {
        guard let d = SpeedField.bytes(from: download), let u = SpeedField.bytes(from: upload) else { return nil }
        return (d, u)
    }

    private var share: ShareLimits? {
        switch mode {
        case .global: return ShareLimits()
        case .unlimited: return ShareLimits(ratio: -1, seedingMinutes: -1, inactiveSeedingMinutes: -1)
        case .custom:
            let ratioValue = ratio.isEmpty ? -1 : (try? Double(ratio, format: .number)) ?? -9
            let minutesValue = minutes.isEmpty ? -1 : Int64(minutes) ?? -9
            guard ratioValue >= -1, minutesValue >= -1, !(ratio.isEmpty && minutes.isEmpty) else { return nil }
            return ShareLimits(
                ratio: ratioValue, seedingMinutes: minutesValue,
                inactiveSeedingMinutes: torrent?.inactiveSeedingTimeLimit ?? -2)
        }
    }

    var body: some View {
        FormSheet("Limits", canSave: speeds != nil && share != nil, onFinish: onFinish) {
            let speeds = speeds ?? (0, 0)
            let share = share ?? ShareLimits()
            return { [hashes] client in
                try await client.setLimits(hashes, download: speeds.0, upload: speeds.1)
                try await client.setShareLimits(hashes, share)
            }
        } content: {
            Section("Speed") {
                SpeedField(title: "Download", text: $download)
                SpeedField(title: "Upload", text: $upload)
            }
            Section("Seeding") {
                Picker("Stop seeding", selection: $mode) {
                    ForEach(ShareMode.allCases) { Text($0.rawValue).tag($0) }
                }
                if mode == .custom {
                    LabeledContent("At ratio") {
                        TextField("No limit", text: $ratio).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("After minutes") {
                        TextField("No limit", text: $minutes).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                }
            }
            if hashes.count > 1 {
                Section { EmptyView() } footer: { Text("These values replace the limits on all \(hashes.count) selected torrents.") }
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard hashes.count == 1, let torrent else { return }
        download = SpeedField.text(for: torrent.downloadLimit)
        upload = SpeedField.text(for: torrent.uploadLimit)
        if torrent.ratioLimit >= 0 || torrent.seedingTimeLimit >= 0 {
            mode = .custom
            if torrent.ratioLimit >= 0 { ratio = torrent.ratioLimit.formatted(.number.grouping(.never)) }
            if torrent.seedingTimeLimit >= 0 { minutes = String(torrent.seedingTimeLimit) }
        } else if torrent.ratioLimit == -1, torrent.seedingTimeLimit == -1 {
            mode = .unlimited
        }
    }
}

private struct LocationForm: View {
    let hashes: Set<String>
    let torrent: Torrent?
    let onFinish: () -> Void
    @State private var path = ""

    var body: some View {
        FormSheet("Move Files", saveTitle: "Move", canSave: !path.isEmpty, onFinish: onFinish) {
            return { [hashes, path] client in try await client.setLocation(hashes, path) }
        } content: {
            Section {
                TextField("Folder on the server", text: $path, axis: .vertical)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } footer: {
                Text("qBittorrent moves the downloaded files to this folder on the server.")
            }
        }
        .onAppear { path = torrent?.savePath ?? "" }
    }
}

private struct RenameForm: View {
    let torrent: Torrent?
    let onFinish: () -> Void
    @State private var name = ""

    var body: some View {
        FormSheet("Rename", canSave: !name.isEmpty && torrent != nil, onFinish: onFinish) {
            let hash = torrent?.hash ?? ""
            return { [name] client in try await client.rename(hash, to: name) }
        } content: {
            Section {
                TextField("Name", text: $name, axis: .vertical)
            } footer: {
                Text("Changes the name in the list. Files on disk keep their names.")
            }
        }
        .onAppear { name = torrent?.name ?? "" }
    }
}
