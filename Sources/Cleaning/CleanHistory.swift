import Foundation
import CleanerCore

/// Bir temizliğin yerel kaydı: yalnızca yol, boyut ve tarih tutar.
public struct Receipt: Codable, Sendable, Identifiable, Equatable {
    public struct Item: Codable, Sendable, Identifiable, Equatable {
        public let id: UUID
        public let original: String
        /// Çöp Kutusu'ndaki yeri; macOS bildirmediyse nil.
        public let trashed: String?
        public let bytes: Int64
        public let identity: FileIdentity?

        public init(id: UUID = UUID(), original: String, trashed: String?, bytes: Int64, identity: FileIdentity?) {
            self.id = id; self.original = original; self.trashed = trashed; self.bytes = bytes; self.identity = identity
        }

        /// Çöp Kutusu'nda hâlâ aynı öğe duruyor mu?
        public var isInTrash: Bool {
            guard let trashed, let identity else { return false }
            return FileIdentity(of: URL(fileURLWithPath: trashed)) == identity
        }

        /// Finder'dan eski yerine geri konmuş mu?
        public var isBack: Bool { identity != nil && FileIdentity(of: URL(fileURLWithPath: original)) == identity }
    }

    public let id: UUID
    public let date: Date
    public var items: [Item]
    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    public init(id: UUID = UUID(), date: Date = Date(), items: [Item]) { self.id = id; self.date = date; self.items = items }
}

public struct CleanHistory: Sendable {
    public static let limit = 50
    private let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    /// Yeniden eskiye.
    public func load() -> [Receipt] {
        (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([Receipt].self, from: $0) } ?? []
    }

    public func save(_ receipts: [Receipt]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(receipts.prefix(Self.limit))).write(to: fileURL, options: .atomic)
    }
}

/// Çöp Kutusu'ndaki öğeyi eski yerine koyar. Orada başka bir öğe varsa asla üzerine yazmaz.
public struct Restorer: Sendable {
    public enum Failure: Error, Equatable, LocalizedError {
        case unknownPlace, notInTrash, occupied, noAccess, other(String)

        public var errorDescription: String? {
            switch self {
            case .unknownPlace: "Çöp Kutusu'ndaki yeri bilinmiyor; Çöp Kutusu'nu açıp sağ tıkla → Geri Koy'u kullan."
            case .notInTrash: "Artık Çöp Kutusu'nda değil; boşaltılmış ya da taşınmış."
            case .occupied: "Eski yerinde aynı adlı bir öğe var; üzerine yazmadık."
            case .noAccess: "macOS Çöp Kutusu'na erişime izin vermedi; Çöp Kutusu'nu açıp sağ tıkla → Geri Koy'u kullan ya da Tam Disk Erişimi ver."
            case .other(let m): m
            }
        }
    }

    private let home: PathKey

    public init(home: URL) { self.home = PathKey(home) }

    public func restore(_ item: Receipt.Item) throws {
        guard let trashed = item.trashed, let identity = item.identity else { throw Failure.unknownPlace }
        let target = URL(fileURLWithPath: item.original)
        // Kayıt dosyası elle değiştirilmiş olabilir; ev klasörünün dışına hiçbir şey konmaz.
        guard PathKey(placeOf: target).isInside(home), !item.original.split(separator: "/").contains("..") else { throw Failure.unknownPlace }
        var st = stat()
        guard lstat(trashed, &st) == 0 else { throw errno == EPERM || errno == EACCES ? Failure.noAccess : Failure.notInTrash }
        guard FileIdentity(device: Int64(st.st_dev), inode: UInt64(st.st_ino)) == identity else { throw Failure.notInTrash }
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Kontrol ile taşıma arasında boşluk bırakmaz: hedef varsa çekirdek reddeder.
        guard renamex_np(trashed, item.original, UInt32(RENAME_EXCL)) == 0 else {
            switch errno {
            case EEXIST: throw Failure.occupied
            case EPERM, EACCES: throw Failure.noAccess
            default: throw Failure.other(String(cString: strerror(errno)))
            }
        }
    }
}
