import Foundation
import Observation

/// Live state for one server: polls it while running and performs actions against it.
@MainActor @Observable
public final class TorrentStore {
    public enum Phase: Equatable, Sendable {
        case connecting
        case online
        /// Temporarily unreachable; still retrying.
        case retrying(String)
        /// Needs the person to fix something; polling has stopped.
        case failed(String)
    }

    public struct SpeedSample: Identifiable, Sendable {
        public let id: Int
        public let date: Date
        public let download: Int64
        public let upload: Int64
    }

    public let config: ServerConfig
    public let client: QBClient
    public private(set) var phase = Phase.connecting
    public private(set) var data = MainData()
    public private(set) var serverVersion = ""
    public private(set) var speedHistory: [SpeedSample] = []
    /// The most recent failed action, for presentation. Set to nil to dismiss.
    public var actionError: String?

    @ObservationIgnored public var refreshInterval: Duration = .seconds(2)
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Error>?
    @ObservationIgnored private var nextSampleID = 0

    public init(config: ServerConfig, client: QBClient) {
        self.config = config
        self.client = client
    }

    public var isRunning: Bool { pollTask != nil }
    public func torrent(_ hash: String) -> Torrent? { data.torrents[hash] }

    // MARK: Polling

    public func start() {
        guard pollTask == nil else { return }
        // Only an explicit retry leaves `failed`: silently repeating a bad login gets the device banned.
        if case .failed = phase { return }
        pollTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let wait = await self?.pollOnce(failures: &failures) else { break }
                do { try await Task.sleep(for: wait) } catch { break }
            }
        }
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    public func retry() {
        stop()
        phase = .connecting
        start()
    }

    /// Returns how long to wait before polling again, or nil to stop.
    private func pollOnce(failures: inout Int) async -> Duration? {
        do {
            try await refresh()
            failures = 0
            return refreshInterval
        } catch is CancellationError {
            return nil
        } catch {
            guard !Task.isCancelled else { return nil }
            if let error = error as? QBError, error.needsAttention {
                phase = .failed(error.localizedDescription)
                pollTask = nil
                return nil
            }
            failures += 1
            phase = .retrying(error.localizedDescription)
            return .seconds(min(30, 1 << min(failures, 5)))
        }
    }

    /// Fetches the latest changes. Refreshes run one at a time, because each delta builds on the last.
    public func refresh() async throws {
        while let running = refreshTask { _ = try? await running.value }
        try Task.checkCancellation()
        let task = Task {
            defer { refreshTask = nil }
            if serverVersion.isEmpty { serverVersion = try await client.connect() }
            data.apply(try await client.mainData(since: data.rid))
            phase = .online
            recordSpeed()
        }
        refreshTask = task
        try await task.value
    }

    private func recordSpeed() {
        speedHistory.append(SpeedSample(
            id: nextSampleID, date: .now, download: data.server.downloadSpeed, upload: data.server.uploadSpeed))
        nextSampleID += 1
        if speedHistory.count > 150 { speedHistory.removeFirst(speedHistory.count - 150) }
    }

    // MARK: Actions

    /// Runs an action, then refreshes so its effect shows right away. Failures land in `actionError`.
    @discardableResult
    public func run(_ action: @Sendable (QBClient) async throws -> Void) async -> Bool {
        do {
            try await perform(action)
            return true
        } catch is CancellationError {
            return false
        } catch {
            actionError = error.localizedDescription
            return false
        }
    }

    /// Like `run`, for callers that present failures themselves.
    public func perform(_ action: @Sendable (QBClient) async throws -> Void) async throws {
        try await action(client)
        // The action itself worked; polling reports any connection trouble from here.
        try? await refresh()
    }
}
