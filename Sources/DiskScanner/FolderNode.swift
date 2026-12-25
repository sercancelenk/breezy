import Foundation

/// Taranmış bir klasör ya da dosya. Klasörün boyutu içindeki her şeyi kapsar: silinince ne gidecekse odur.
public struct FolderNode: Sendable, Identifiable, Equatable {
    public enum Kind: Sendable, Equatable {
        case folder, file
        /// Paket, git deposunun içi, cihaz yedeği, uygulama verisi: bölünmeyen bütün.
        case whole
    }

    public var id: String { path }
    public let path: String
    public let kind: Kind
    public var bytes: Int64
    public var files: Int
    public var newest: Date?
    /// Sıfırdan büyükse boyut bir alt sınırdır.
    public var unreadable: Int
    /// Yalnızca iCloud'da duran dosyalar ve oradaki boyutları.
    public var cloudFiles: Int
    public var cloudBytes: Int64
    public var repositories: Int
    /// Büyükten küçüğe; `HomeScanner.floor` altındakiler yalnızca `restBytes`/`restCount` içinde sayılır.
    public var children: [FolderNode]
    public var restBytes: Int64
    public var restCount: Int

    public init(path: String, kind: Kind, bytes: Int64, files: Int = 1, newest: Date? = nil, unreadable: Int = 0,
                cloudFiles: Int = 0, cloudBytes: Int64 = 0, repositories: Int = 0, children: [FolderNode] = [],
                restBytes: Int64 = 0, restCount: Int = 0) {
        self.path = path; self.kind = kind; self.bytes = bytes; self.files = files; self.newest = newest
        self.unreadable = unreadable; self.cloudFiles = cloudFiles; self.cloudBytes = cloudBytes
        self.repositories = repositories; self.children = children; self.restBytes = restBytes; self.restCount = restCount
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: kind != .file) }
    public var name: String { (path as NSString).lastPathComponent }

    public func node(at target: String) -> FolderNode? {
        if target == path { return self }
        guard target.hasPrefix(path + "/") else { return nil }
        for c in children { if let hit = c.node(at: target) { return hit } }
        return nil
    }

    /// Taşınan öğeler ağaçtan düşer, üst klasörlerin toplamları da küçülür.
    public func removing(_ targets: Set<String>) -> FolderNode {
        guard targets.contains(where: { $0.hasPrefix(path + "/") }) else { return self }
        var out = self
        out.children = children.compactMap { c in
            let kept = targets.contains(c.path) ? nil : c.removing(targets)
            out.bytes -= c.bytes - (kept?.bytes ?? 0)
            out.files -= c.files - (kept?.files ?? 0)
            out.repositories -= c.repositories - (kept?.repositories ?? 0)
            return kept
        }.sorted { $0.bytes > $1.bytes }
        out.bytes = max(0, out.bytes); out.files = max(0, out.files)
        return out
    }
}
