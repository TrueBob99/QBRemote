import QBKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let torrent = UTType(importedAs: "org.bittorrent.torrent", conformingTo: .data)
}

private struct AddFailure: LocalizedError {
    let names: [String]
    let total: Int
    var errorDescription: String? {
        let list = names.formatted(.list(type: .and))
        let rest = names.count < total ? " Everything else was added." : ""
        return "Couldn't add \(list). It may be invalid or already in the list.\(rest)"
    }
}

struct AddTorrentView: View {
    @Environment(TorrentStore.self) private var store
    @State private var links: String
    @State private var files: [TorrentUpload]
    @State private var options = AddTorrentOptions()
    @State private var newTags = ""
    @State private var chosenTags: Set<String> = []
    @State private var isPickingFiles = false
    @State private var fileError: String?

    init(request: AddRequest) {
        links = request.links
        files = request.files
    }

    private var linkList: [String] {
        links.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        FormSheet("Add Torrent", saveTitle: "Add", canSave: !linkList.isEmpty || !files.isEmpty) {
            var options = options
            options.tags = chosenTags.sorted() + splitTags(newTags)
            return { [linkList, files, options] client in
                // Try everything, so that one duplicate doesn't block the rest.
                var failures: [String] = []
                if !linkList.isEmpty {
                    do { try await client.add(links: linkList, options: options) } catch QBError.addFailed {
                        failures.append("the links")
                    }
                }
                for file in files {
                    do { try await client.add(file: file.data, named: file.name, options: options) } catch {
                        guard let error = error as? QBError, !error.needsAttention else { throw error }
                        failures.append(file.name)
                    }
                }
                if !failures.isEmpty { throw AddFailure(names: failures, total: files.count + (linkList.isEmpty ? 0 : 1)) }
            }
        } content: {
            Section("Links") {
                TextField("Magnet links, URLs or hashes, one per line", text: $links, axis: .vertical)
                    .lineLimit(3...8)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                PasteButton(payloadType: String.self) { strings in
                    let pasted = strings.joined(separator: "\n")
                    links = links.isEmpty ? pasted : links + "\n" + pasted
                }
            }
            Section("Files") {
                ForEach(files) { Label($0.name, systemImage: "doc") }
                    .onDelete { files.remove(atOffsets: $0) }
                Button("Choose .torrent Files…", systemImage: "folder") { isPickingFiles = true }
                if let fileError { Text(fileError).font(.footnote).foregroundStyle(.red) }
            }
            Section("Options") {
                Toggle("Start immediately", isOn: $options.startImmediately)
                Picker("Category", selection: $options.category) {
                    Text("None").tag("")
                    ForEach(store.data.categories.keys.sorted(), id: \.self) { Text($0).tag($0) }
                }
                TextField("Save folder (server default if blank)", text: $options.savePath)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
            Section("Tags") {
                TagToggles(tags: store.data.tags, chosen: $chosenTags)
                TextField("New tags, separated with commas", text: $newTags)
            }
            Section("Advanced") {
                Toggle("Download in order", isOn: $options.sequential)
                Toggle("First and last pieces first", isOn: $options.firstLastPiecePriority)
                Toggle("Skip hash check", isOn: $options.skipHashCheck)
            }
        }
        .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: [.torrent], allowsMultipleSelection: true) { result in
            do {
                fileError = nil
                files += try result.get().map(TorrentUpload.init(contentsOf:))
            } catch {
                fileError = error.localizedDescription
            }
        }
    }
}
