import Foundation
import DiskMonitor

/// Diskin bir parçası. Parçaların toplamı her zaman diskin toplamıdır; hiçbir bayt iki kez sayılmaz.
public struct DiskPart: Equatable, Sendable, Identifiable {
    public enum Kind: CaseIterable, Sendable {
        /// Ölçemediğimiz her şey: macOS, diğer kullanıcılar, okunamayan yerler. Her zaman farktan bulunur.
        case system
        /// Ev klasörü ölçülmeden önce kullanılan alanın tamamı.
        case used
        case files, trash
        /// Temizlenebilir ama kararı kullanıcıya kalan.
        case decide
        case safe
        /// Güvenli ve kararı kullanıcıya kalan ayrılmadan önce: önceki taramadan kalan toplam.
        case cleanable
        /// macOS'in gerektiğinde açabileceği alan.
        case purgeable
        case free
    }

    public let kind: Kind
    public let bytes: Int64
    /// Okunamayan yerler var; sayı bir alt sınır.
    public let isAtLeast: Bool
    public var id: Kind { kind }

    public init(kind: Kind, bytes: Int64, isAtLeast: Bool = false) {
        self.kind = kind; self.bytes = bytes; self.isAtLeast = isAtLeast
    }

    /// Bir ölçüm ve alt sınır olup olmadığı.
    public struct Amount: Equatable, Sendable {
        public let bytes: Int64
        public let isAtLeast: Bool

        public init(_ bytes: Int64, isAtLeast: Bool = false) { self.bytes = max(0, bytes); self.isAtLeast = isAtLeast }
    }

    /// Soldan sağa. `cleanable` güvenli olanları da kapsar, `home` temizlenebilirleri kapsar ama Çöp Kutusu'nu kapsamaz.
    /// Ölçülmemiş olan nil verilir ve parça olarak gösterilmez. Eski ya da çakışan ölçümler kullanılan alanı aşamaz.
    public static func split(_ disk: DiskUsage, safe: Amount? = nil, cleanable: Amount? = nil, home: Amount? = nil,
                             trash: Amount? = nil) -> [DiskPart] {
        var left = disk.used
        func take(_ kind: Kind, _ bytes: Int64, _ isAtLeast: Bool) -> DiskPart {
            let b = min(max(0, bytes), left)
            left -= b
            return DiskPart(kind: kind, bytes: b, isAtLeast: isAtLeast)
        }
        let all = max(cleanable?.bytes ?? 0, safe?.bytes ?? 0), isCleanableAtLeast = cleanable?.isAtLeast ?? false
        let safePart = take(.safe, safe?.bytes ?? 0, safe?.isAtLeast ?? false)
        let decide = take(safe == nil ? .cleanable : .decide, all - safePart.bytes, isCleanableAtLeast)
        let trashPart = take(.trash, trash?.bytes ?? 0, trash?.isAtLeast ?? false)
        let files = take(.files, home.map { $0.bytes - safePart.bytes - decide.bytes } ?? 0, home?.isAtLeast ?? false)
        let rest = DiskPart(kind: home == nil ? .used : .system, bytes: left)
        return [rest, files, trashPart, decide, safePart, DiskPart(kind: .purgeable, bytes: disk.purgeable),
                DiskPart(kind: .free, bytes: disk.free)].filter { $0.bytes > 0 }
    }
}
