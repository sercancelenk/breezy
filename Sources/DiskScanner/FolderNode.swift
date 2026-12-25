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
    /// Ölçülen öğenin diskteki numarası; aynı yola sonradan konan başka bir öğeyi ayırt eder.
    public var inode: UInt64
    public var bytes: Int64
    public var files: Int
    public var newest: Date?
    /// Sıfırdan büyükse boyut bir alt sınırdır.
    public var unreadable: Int
    /// Yalnızca iCloud'da duran dosyalar ve oradaki boyutları.
    public var cloudFiles: Int
    public var cloudBytes: Int64
    public var repositories: Int
    /// İçine bağlanmış başka diskler; klasörle birlikte taşınmamaları için sayılır.
    public var mounts: Int
    /// Büyükten küçüğe; `HomeScanner.floor` altındakiler yalnızca `restBytes`/`restCount` içinde sayılır.
    public var children: [FolderNode]
    public var restBytes: Int64
    public var restCount: Int

    public init(path: String, kind: Kind, bytes: Int64, files: Int = 1, newest: Date? = nil, unreadable: Int = 0,
                cloudFiles: Int = 0, cloudBytes: Int64 = 0, repositories: Int = 0, mounts: Int = 0, children: [FolderNode] = [],
                restBytes: Int64 = 0, restCount: Int = 0, inode: UInt64 = 0) {
        self.inode = inode; self.mounts = mounts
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

    /// Taşınan öğe ağaçtan düşer, üst klasörlerin toplamları da küçülür. Öğe tek tek tutulmayacak kadar küçükse
    /// `bytes` en yakın klasörün toplamından çıkarılır. Kök taşındıysa nil.
    public func removing(_ target: String, bytes lost: Int64 = 0) -> FolderNode? {
        if target == path { return nil }
        guard target.hasPrefix(path + "/") else { return self }
        var out = self
        if let i = children.firstIndex(where: { target == $0.path || target.hasPrefix($0.path + "/") }) {
            let old = children[i], new = old.removing(target, bytes: lost)
            if let new { out.children[i] = new } else { out.children.remove(at: i) }
            out.children.sort { $0.bytes > $1.bytes }
            out.bytes -= old.bytes - (new?.bytes ?? 0)
            out.files -= old.files - (new?.files ?? 0)
            out.repositories -= old.repositories - (new?.repositories ?? 0)
        } else {
            let cut = min(max(0, lost), kind == .whole ? bytes : restBytes)
            out.bytes -= cut
            out.restBytes = max(0, restBytes - cut)
        }
        return out
    }
}
