import Foundation
import CleanerCore

/// Menüdeki satırlar. Menü ve açtığı sayfa aynı özeti okur; ayrı hesap yapılmaz.
public enum MenuItem: Hashable, Sendable {
    case overview
    case category(FindingCategory)
    case folder(UserFolder)
    case large
}

/// Bir satırda yazan sayının ne olduğu ve ne kadar güvenilir olduğu.
public struct MenuSummary: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case notScanned, scanning, clean, found
        /// Bazı yerler okunamadı; sayı bir alt sınır.
        case partial
        /// Üzerinden bir günden fazla geçmiş sonuç.
        case stale
    }

    public static let staleAfter: TimeInterval = 24 * 3600

    public let state: State
    public let bytes: Int64
    public let count: Int
    public let scannedAt: Date?

    init(record: ScanRecord?, bytes: Int64, count: Int, isEmpty: Bool? = nil, isScanning: Bool, now: Date) {
        self.bytes = bytes; self.count = count; scannedAt = record?.date
        state = if isScanning { .scanning }
            else if let record {
                if record.isPartial { .partial }
                else if now.timeIntervalSince(record.date) > Self.staleAfter { .stale }
                else if isEmpty ?? (count == 0) { .clean }
                else { .found }
            } else { .notScanned }
    }

    /// Gösterilecek bir sayı var mı?
    public var hasNumber: Bool { state != .notScanned && state != .clean && !(state == .scanning && scannedAt == nil) }
}

struct ScanRecord: Equatable, Sendable {
    let date: Date
    let isPartial: Bool
}

public extension FindingCategory {
    /// "Temizlenebilir" toplama girer mi? Kişisel dosyalar ve cihaz yedekleri girmez.
    var isCleanable: Bool {
        switch self {
        case .cache, .logs, .homebrew, .xcode, .devArtifact, .devCache, .installers: true
        case .large, .backup: false
        }
    }
}
