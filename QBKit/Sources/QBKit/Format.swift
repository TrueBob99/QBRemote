import Foundation

public enum Format {
    /// Binary units, matching what qBittorrent's own interface shows.
    public static func bytes(_ count: Int64) -> String {
        guard count >= 0 else { return "Unknown" }
        guard count >= 1024 else { return "\(count) B" }
        let units = ["KiB", "MiB", "GiB", "TiB", "PiB", "EiB"]
        var value = Double(count) / 1024
        var unit = 0
        while value >= 1023.95, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return String(format: unit < 2 ? "%.1f" : "%.2f", locale: .current, value) + " " + units[unit]
    }

    public static func speed(_ bytesPerSecond: Int64) -> String { bytes(max(0, bytesPerSecond)) + "/s" }

    public static func limit(_ bytesPerSecond: Int64) -> String {
        bytesPerSecond > 0 ? speed(bytesPerSecond) : "Unlimited"
    }

    public static func duration(_ seconds: Int64) -> String {
        guard seconds >= 0, seconds < Torrent.infiniteETA else { return "∞" }
        let (d, h, m, s) = (seconds / 86400, seconds / 3600 % 24, seconds / 60 % 60, seconds % 60)
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m \(s)s" }
        return "\(s)s"
    }

    /// Elapsed time, which unlike an ETA has no "infinite" sentinel.
    public static func elapsed(_ seconds: Int64) -> String {
        seconds >= Torrent.infiniteETA ? "\(seconds / 86400)d" : duration(max(0, seconds))
    }

    public static func ratio(_ value: Double) -> String {
        value < 0 ? "∞" : String(format: "%.2f", locale: .current, value)
    }

    /// Rounds down so that 99.97% never reads as finished.
    public static func percent(_ fraction: Double) -> String {
        let tenths = (min(max(fraction, 0), 1) * 1000 + 1e-9).rounded(.down) / 10
        return tenths == 100 ? "100%" : String(format: "%.1f%%", locale: .current, tenths)
    }
}
