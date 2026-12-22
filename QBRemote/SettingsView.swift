import QBKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(TorrentStore.self) private var store
    @State private var editing: ServerConfig?
    @State private var isAdding = false
    @State private var removing: ServerConfig?

    var body: some View {
        NavigationStack {
            List {
                Section("Servers") {
                    ForEach(model.servers.servers) { server in serverRow(server) }
                    Button("Add Server…", systemImage: "plus") { isAdding = true }
                }
                Section("On This Server") {
                    NavigationLink("qBittorrent Preferences") { PreferencesView() }
                    NavigationLink("Categories and Tags") { LabelsView() }
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $isAdding) { ServerFormView(editing: nil) }
            .sheet(item: $editing) { ServerFormView(editing: $0) }
            .alert("Remove “\(removing?.displayName ?? "")”?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
            ) { server in
                Button("Remove", role: .destructive) { model.remove(server.id) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("This only removes it from the app. Nothing changes on the server.")
            }
        }
    }

    private func serverRow(_ server: ServerConfig) -> some View {
        HStack {
            Button { model.select(server.id) } label: {
                HStack {
                    Image(systemName: "checkmark")
                        .opacity(server.id == model.servers.selectedID ? 1 : 0)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading) {
                        Text(server.displayName)
                        Text(server.url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                }
                .contentShape(.rect)
            }
            .accessibilityAddTraits(server.id == model.servers.selectedID ? .isSelected : [])
            Button("Edit", systemImage: "info.circle") { editing = server }
                .labelStyle(.iconOnly)
                .foregroundStyle(.tint)
        }
        // Separate styles keep the two buttons in one row independently tappable.
        .buttonStyle(.plain)
        .swipeActions {
            Button("Remove", systemImage: "trash") { removing = server }.tint(.red)
        }
    }
}

struct ServerFormView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private let original: ServerConfig?
    @State private var name: String
    @State private var address: String
    @State private var auth: AuthMethod
    @State private var username: String
    @State private var secret = ""
    @State private var trustsSelfSigned: Bool
    @State private var fingerprint: String?
    @State private var isTesting = false
    @State private var error: String?

    init(editing original: ServerConfig?) {
        self.original = original
        name = original?.name ?? ""
        address = original?.url.absoluteString ?? ""
        auth = original?.auth ?? .password
        username = original?.username ?? "admin"
        trustsSelfSigned = original?.trustsSelfSigned ?? false
        fingerprint = original?.pinnedFingerprint
    }

    private var config: ServerConfig? {
        guard let url = ServerConfig.parseURL(address) else { return nil }
        var config = original ?? ServerConfig(url: url)
        config.name = name.trimmingCharacters(in: .whitespaces)
        config.url = url
        config.auth = auth
        config.username = username
        config.trustsSelfSigned = trustsSelfSigned
        // A certificate is only meaningful for the server it was seen on.
        config.pinnedFingerprint = trustsSelfSigned && url == original?.url ? fingerprint : nil
        return config
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (optional)", text: $name)
                    TextField("192.168.1.10:8080", text: $address)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("Server")
                } footer: {
                    if config?.isInsecureOverInternet == true {
                        Label("This address isn't encrypted, so your password could be read in transit. Use https or a VPN outside your own network.",
                              systemImage: "lock.open")
                            .foregroundStyle(.orange)
                    }
                }
                Section {
                    Picker("Authentication", selection: $auth) {
                        ForEach(AuthMethod.allCases) { Text($0.label).tag($0) }
                    }
                    if auth == .password {
                        TextField("Username", text: $username)
                            .textContentType(.username)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                    if auth != .none {
                        SecureField(auth == .password ? "Password" : "API key", text: $secret)
                            .textContentType(.password)
                    }
                } footer: {
                    switch auth {
                    case .password: EmptyView()
                    case .apiKey: Text("API keys need qBittorrent 5.2 or later. Create one in its Web UI options.")
                    case .none: Text("For servers that skip sign-in for your network.")
                    }
                }
                Section {
                    Toggle("Trust self-signed certificate", isOn: $trustsSelfSigned)
                    if trustsSelfSigned, let fingerprint {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Trusted certificate (SHA-256)")
                            Text(fingerprint).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        Button("Reset Trusted Certificate") { self.fingerprint = nil }
                    }
                } footer: {
                    Text("Trusts the certificate seen on first connection and refuses to connect if it changes.")
                }
            }
            .disabled(isTesting)
            .navigationTitle(original == nil ? "Add Server" : "Edit Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isTesting {
                        ProgressView()
                    } else {
                        Button("Save") { test() }.disabled(config == nil)
                    }
                }
            }
            .alert("Couldn't connect", isPresented: $error.isPresent) {
                Button("Save Anyway") { if let config { save(config) } }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
            .onAppear { if let original { secret = model.servers.secret(for: original) } }
        }
        .interactiveDismissDisabled(isTesting)
    }

    /// Connects before saving, so mistakes surface while the form is still open.
    private func test() {
        guard var config else { return }
        let transport = URLSessionTransport(config: config)
        let client = QBClient(config: config, secret: secret, transport: transport)
        isTesting = true
        Task {
            defer { isTesting = false }
            do {
                try await client.connect()
                await client.logout()
                config.pinnedFingerprint = config.pinnedFingerprint ?? transport.acceptedFingerprint
                save(config)
            } catch let failure {
                error = failure.localizedDescription
            }
        }
    }

    private func save(_ config: ServerConfig) {
        do {
            try model.save(config, secret: secret)
            dismiss()
        } catch let failure {
            error = failure.localizedDescription
        }
    }
}

/// Categories and tags defined on the server.
private struct LabelsView: View {
    @Environment(TorrentStore.self) private var store
    @State private var category: CategoryDraft?
    @State private var newTag = ""

    struct CategoryDraft: Identifiable {
        let id = UUID()
        var name = ""
        var path = ""
        var isNew = true
    }

    var body: some View {
        let categories = store.data.categories.keys.sorted()
        let tags = store.data.tags.sorted()
        List {
            Section("Categories") {
                ForEach(categories, id: \.self) { name in
                    let path = store.data.categories[name] ?? ""
                    Button { category = CategoryDraft(name: name, path: path, isNew: false) } label: {
                        VStack(alignment: .leading) {
                            Text(name)
                            Text(path.isEmpty ? "Default folder" : path).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    let names = offsets.map { categories[$0] }
                    Task { await store.run { client in for name in names { try await client.removeCategory(name) } } }
                }
                Button("New Category…", systemImage: "plus") { category = CategoryDraft() }
            }
            Section("Tags") {
                ForEach(tags, id: \.self) { Text($0) }
                    .onDelete { offsets in
                        let names = offsets.map { tags[$0] }
                        Task { await store.run { client in for name in names { try await client.deleteTag(name) } } }
                    }
                TextField("New tag", text: $newTag)
                    .submitLabel(.done)
                    .onSubmit {
                        let tag = newTag.trimmingCharacters(in: .whitespaces)
                        guard !tag.isEmpty else { return }
                        Task { if await store.run({ try await $0.createTag(tag) }) { newTag = "" } }
                    }
            }
        }
        .navigationTitle("Categories and Tags")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $category) { CategoryForm(draft: $0) }
    }
}

private struct CategoryForm: View {
    @State private var draft: LabelsView.CategoryDraft

    init(draft: LabelsView.CategoryDraft) { self.draft = draft }

    var body: some View {
        FormSheet(draft.isNew ? "New Category" : draft.name, canSave: !draft.name.isEmpty) {
            let (name, path, isNew) = (draft.name, draft.path, draft.isNew)
            return { client in
                if isNew {
                    try await client.createCategory(name, savePath: path)
                } else {
                    try await client.editCategory(name, savePath: path)
                }
            }
        } content: {
            if draft.isNew { TextField("Name", text: $draft.name) }
            Section {
                TextField("Save folder", text: $draft.path)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } footer: {
                Text("Leave blank to use the default folder.")
            }
        }
    }
}
