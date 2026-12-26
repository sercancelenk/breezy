import Foundation

public enum FindingCategory: String, Sendable, Codable, CaseIterable {
    case cache, logs, homebrew, xcode, devArtifact, devCache, large, backup, installers

    public var title: String {
        switch self {
        case .cache: "Uygulama önbellekleri"
        case .logs: "Log dosyaları"
        case .homebrew: "Homebrew önbelleği"
        case .xcode: "Xcode"
        case .devArtifact: "Geliştirici çıktıları"
        case .devCache: "Geliştirici önbellekleri"
        case .large: "Büyük dosyalar"
        case .backup: "Cihaz yedekleri"
        case .installers: "Kurulum dosyaları"
        }
    }
}

public enum Confidence: Int, Sendable, Codable, Comparable {
    case low, medium, high

    public static func < (a: Confidence, b: Confidence) -> Bool { a.rawValue < b.rawValue }

    public init?(label: String) {
        switch label.trimmingCharacters(in: .whitespaces).lowercased() {
        case "low": self = .low
        case "medium": self = .medium
        case "high": self = .high
        default: return nil
        }
    }

    public var title: String {
        switch self {
        case .low: "Düşük"
        case .medium: "Orta"
        case .high: "Yüksek"
        }
    }
}

/// Önerinin dayandığı kanıt: `place` içinde `since` tarihinden beri hiçbir dosya değişmedi.
public struct Quiet: Sendable, Hashable {
    public let place: URL
    public let since: Date

    public init(place: URL, since: Date) { self.place = place; self.since = since }
}

public struct Finding: Sendable, Identifiable, Hashable {
    public var id: String { url.path }
    public let url: URL
    public var size: Int64
    public let category: FindingCategory
    public var confidence: Confidence
    /// Kuralın verdiği güven; AI bunun en fazla bir seviye üstüne çıkabilir (tekrar çalıştırmalarda da).
    public let ruleConfidence: Confidence
    public var reason: String
    public let lastModified: Date?
    public var impact: Impact
    /// Kural öğeyi bulduysa ama önermek için kanıtı yoksa nedeni.
    public var caution: String?
    /// Dolu ise öğe silinemez: korunan ya da hariç tutulan bir yer içeriyor.
    public var blockReason: String?
    /// Onay ekranında ayrıca söylenmesi gerekenler.
    public var warnings: [String] = []
    /// iCloud ile eşitleniyor: silinirse diğer aygıtlardan da silinir.
    public var isSynced = false
    /// Klasörse içindeki dosya sayısı.
    public var fileCount: Int?
    /// Tarama anındaki kimliği ve içindeki en yeni dosyanın tarihi; silmeden hemen önce karşılaştırılır.
    public var identity: FileIdentity?
    public var newest: Date?
    /// Öneri öğenin kullanılmamasına dayanıyorsa kanıtı; silmeden hemen önce yeniden sınanır.
    public var quiet: Quiet?

    public init(url: URL, size: Int64, category: FindingCategory, confidence: Confidence,
                reason: String, lastModified: Date?, impact: Impact = .routine,
                ruleConfidence: Confidence? = nil, caution: String? = nil, blockReason: String? = nil, fileCount: Int? = nil,
                identity: FileIdentity? = nil, newest: Date? = nil, quiet: Quiet? = nil) {
        self.quiet = quiet
        self.identity = identity
        self.newest = newest
        self.fileCount = fileCount
        self.caution = caution
        self.blockReason = blockReason
        self.ruleConfidence = ruleConfidence ?? confidence
        self.impact = impact
        self.url = url
        self.size = size
        self.category = category
        self.confidence = confidence
        self.reason = reason
        self.lastModified = lastModified
    }
}
