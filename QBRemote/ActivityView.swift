import Charts
import QBKit
import SwiftUI

struct ActivityView: View {
    @Environment(TorrentStore.self) private var store
    @State private var isEditingLimits = false

    var body: some View {
        let server = store.data.server
        NavigationStack {
            List {
                ConnectionBanner()
                Section {
                    HStack {
                        speed("Download", server.downloadSpeed, "arrow.down", .blue)
                        Spacer()
                        speed("Upload", server.uploadSpeed, "arrow.up", .green)
                    }
                    chart
                }
                Section("Limits") {
                    Toggle("Alternative speed limits", isOn: Binding(
                        get: { server.usesAlternativeLimits },
                        set: { _ in Task { await store.run { try await $0.toggleAlternativeLimits() } } }))
                    LabeledContent("Download", value: Format.limit(server.downloadLimit))
                    LabeledContent("Upload", value: Format.limit(server.uploadLimit))
                    Button("Change Limits…") { isEditingLimits = true }
                }
                Section("This Session") {
                    LabeledContent("Downloaded", value: Format.bytes(server.downloadedSession))
                    LabeledContent("Uploaded", value: Format.bytes(server.uploadedSession))
                }
                Section("All Time") {
                    LabeledContent("Downloaded", value: Format.bytes(server.downloadedAllTime))
                    LabeledContent("Uploaded", value: Format.bytes(server.uploadedAllTime))
                    LabeledContent("Ratio", value: server.globalRatio)
                }
                Section("Server") {
                    LabeledContent("Network", value: network(server.connectionStatus))
                    LabeledContent("Peers connected", value: server.peerConnections.formatted())
                    LabeledContent("DHT nodes", value: server.dhtNodes.formatted())
                    if let free = server.freeSpace { LabeledContent("Free space", value: Format.bytes(free)) }
                    LabeledContent("qBittorrent", value: store.serverVersion)
                }
            }
            .monospacedDigit()
            .navigationTitle("Activity")
            .refreshable { try? await store.refresh() }
            .sheet(isPresented: $isEditingLimits) {
                GlobalLimitsForm(server: server)
            }
        }
    }

    private func network(_ status: String) -> String {
        switch status {
        case "connected": "Connected"
        case "firewalled": "Behind a firewall"
        case "disconnected": "Disconnected"
        default: "Unknown"
        }
    }

    private func speed(_ title: String, _ value: Int64, _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol).font(.caption).foregroundStyle(color)
            Text(Format.speed(value)).font(.title2.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
    }

    private var chart: some View {
        Chart {
            ForEach(store.speedHistory) { sample in
                LineMark(
                    x: .value("Time", sample.date), y: .value("Speed", sample.download),
                    series: .value("Direction", "Download"))
                    .foregroundStyle(Color.blue)
            }
            ForEach(store.speedHistory) { sample in
                LineMark(
                    x: .value("Time", sample.date), y: .value("Speed", sample.upload),
                    series: .value("Direction", "Upload"))
                    .foregroundStyle(Color.green)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let bytes = value.as(Int64.self) { Text(Format.speed(bytes)) }
                }
            }
        }
        .frame(height: 180)
        .accessibilityLabel("Recent transfer speeds")
    }
}

private struct GlobalLimitsForm: View {
    @State private var download: String
    @State private var upload: String
    private let usesAlternative: Bool

    init(server: ServerState) {
        usesAlternative = server.usesAlternativeLimits
        download = SpeedField.text(for: server.downloadLimit)
        upload = SpeedField.text(for: server.uploadLimit)
    }

    var body: some View {
        let down = SpeedField.bytes(from: download)
        let up = SpeedField.bytes(from: upload)
        FormSheet("Speed Limits", canSave: down != nil && up != nil) {
            return { client in try await client.setGlobalLimits(download: down ?? 0, upload: up ?? 0) }
        } content: {
            Section {
                SpeedField(title: "Download", text: $download)
                SpeedField(title: "Upload", text: $upload)
            } footer: {
                Text(usesAlternative
                    ? "Alternative limits are on, so this changes the alternative limits."
                    : "Applies to all torrents together.")
            }
        }
    }
}
