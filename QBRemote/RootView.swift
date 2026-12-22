import QBKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var isAddingServer = false

    var body: some View {
        @Bindable var model = model
        Group {
            if let store = model.store {
                MainTabs()
                    .environment(store)
                    // A new server gets fresh navigation, filters and selections.
                    .id(ObjectIdentifier(store))
                    .onChange(of: store.phase) { _, phase in
                        if phase == .online { model.rememberCertificate() }
                    }
            } else {
                welcome
            }
        }
        .sheet(isPresented: $isAddingServer) { ServerFormView(editing: nil) }
        .alert("Couldn't open the file", isPresented: $model.openError.isPresent) {
            Button("OK") {}
        } message: {
            Text(model.openError ?? "")
        }
    }

    private var welcome: some View {
        ContentUnavailableView {
            Label("Connect to qBittorrent", systemImage: "server.rack")
        } description: {
            Text("Turn on the Web User Interface in qBittorrent's options, then add its address here.")
        } actions: {
            Button("Add Server") { isAddingServer = true }
                .buttonStyle(.borderedProminent)
        }
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(TorrentStore.self) private var store

    var body: some View {
        @Bindable var model = model
        @Bindable var store = store
        TabView {
            Tab("Torrents", systemImage: "arrow.down.circle") { TorrentListView() }
            Tab("Activity", systemImage: "chart.xyaxis.line") { ActivityView() }
            Tab("Settings", systemImage: "gearshape") { SettingsView() }
            Tab("Search", systemImage: "magnifyingglass", role: .search) { SearchView() }
        }
        .tabViewStyle(.sidebarAdaptable)
        .sheet(item: $model.pendingAdd) { AddTorrentView(request: $0) }
        .alert("Something went wrong", isPresented: $store.actionError.isPresent) {
            Button("OK") {}
        } message: {
            Text(store.actionError ?? "")
        }
    }
}

/// Shows why the list may be stale, with a way to fix it.
struct ConnectionBanner: View {
    @Environment(TorrentStore.self) private var store

    var body: some View {
        switch store.phase {
        case .online, .connecting:
            EmptyView()
        case .retrying(let message):
            banner(message, title: "Reconnecting…", symbol: "wifi.exclamationmark", tint: .orange)
        case .failed(let message):
            banner(message, title: "Not connected", symbol: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func banner(_ message: String, title: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Retry") { store.retry() }
                .font(.subheadline)
                .buttonStyle(.bordered)
        }
    }
}

extension Binding where Value == String? {
    /// Presents while an optional has a value; dismissing clears it.
    var isPresent: Binding<Bool> {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}

extension TorrentState {
    var color: Color {
        if isErrored { return .red }
        if isStopped { return self == .stoppedUP ? .green : .gray }
        if isQueued || isStalled { return .secondary }
        if isChecking || self == .moving { return .orange }
        return isSeeding ? .green : .blue
    }

    var symbol: String {
        if isErrored { return "exclamationmark.circle.fill" }
        if self == .stoppedUP { return "checkmark.circle.fill" }
        if self == .stoppedDL { return "stop.circle.fill" }
        if isQueued { return "clock" }
        if isChecking { return "magnifyingglass.circle.fill" }
        if self == .moving { return "folder.circle.fill" }
        return isSeeding ? "arrow.up.circle.fill" : "arrow.down.circle.fill"
    }
}
