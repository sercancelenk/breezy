import Foundation

/// Diskin o anki gerçek durumu. Dört parça her zaman toplama eşittir.
public struct DiskUsage: Equatable, Sendable {
    public let total: Int64
    /// Şu an gerçekten boş.
    public let free: Int64
    /// macOS'in gerektiğinde kendisinin açabileceği alan; ne zaman ve ne kadar açılacağına macOS karar verir.
    public let purgeable: Int64

    public init(total: Int64, free: Int64, purgeable: Int64 = 0) {
        self.total = max(0, total)
        self.free = min(max(0, free), self.total)
        self.purgeable = min(max(0, purgeable), self.total - self.free)
    }

    public var used: Int64 { total - free - purgeable }
    public var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
    public var percent: Int { Int((fraction * 100).rounded()) }
}

public enum DiskMonitor {
    /// Sonraki sürümlerde ayarlardan değiştirilebilecek.
    public static let defaultThreshold = 0.70

    public struct Unavailable: Error { public init() {} }

    /// Ev klasörünün bulunduğu disk. Değer okunamazsa "dolu" değil, hata döner.
    public static func current(at url: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> DiskUsage {
        let v = try URL(fileURLWithPath: url.path, isDirectory: true).resourceValues(
            forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        return try usage(total: v.volumeTotalCapacity.map(Int64.init), free: v.volumeAvailableCapacity.map(Int64.init),
                         important: v.volumeAvailableCapacityForImportantUsage)
    }

    static func usage(total: Int64?, free: Int64?, important: Int64?) throws -> DiskUsage {
        guard let total, total > 0, let free else { throw Unavailable() }
        // Bazı birimler "önemli kullanım" değerini 0 bildirir; o zaman yalnızca gerçek boş alan bilinir.
        return DiskUsage(total: total, free: free, purgeable: max(0, (important ?? 0) - free))
    }

    public static func shouldWarn(_ usage: DiskUsage, threshold: Double = defaultThreshold) -> Bool {
        usage.total > 0 && usage.fraction >= threshold
    }

    public static func message(for usage: DiskUsage) -> String {
        let free = usage.free.formatted(.byteCount(style: .file).locale(Locale(identifier: "tr_TR")))
        return "Diskin %\(usage.percent) dolu, \(free) boş. Breezy'ye ne dersin?"
    }
}
