import Foundation

/// Bir klasörün ölçümü. `unreadable` sıfırdan büyükse `bytes` bir alt sınırdır.
public struct SizeResult: Sendable, Equatable {
    public var bytes: Int64 = 0
    public var files = 0
    public var unreadable = 0
    /// Yalnızca iCloud'da duran, bu Mac'te yer kaplamayan öğeler.
    public var cloudOnly = 0
    public var newest: Date?
    /// İçine bağlanmış başka diskler; sayılmazlar.
    public var mounts = 0
    /// Tarama yarıda kesilmediyse doğru.
    public var isComplete = true

    public init(bytes: Int64 = 0, files: Int = 0, unreadable: Int = 0) {
        self.bytes = bytes; self.files = files; self.unreadable = unreadable
    }
}

public enum DirectorySizer {
    public static func size(of url: URL, cancel: CancelFlag? = nil) -> Int64 { measure(url, cancel: cancel).bytes }

    /// Ayrılmış (allocated) boyut, `du` gibi: hard link bir kez sayılır, sembolik bağlantılar takip edilmez,
    /// başka diske geçilmez.
    public static func measure(_ url: URL, cancel: CancelFlag? = nil) -> SizeResult {
        var out = SizeResult()
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            if errno != ENOENT && errno != ENOTDIR { out.unreadable = 1 }
            return out
        }
        var links = Set<UInt64>()
        let kind = st.st_mode & S_IFMT
        if kind == S_IFREG { out.add(st, links: &links); return out }
        guard kind == S_IFDIR else { return out }
        var argv: [UnsafeMutablePointer<CChar>?] = [strdup(url.path), nil]
        defer { free(argv[0]) }
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { out.unreadable = 1; return out }
        defer { fts_close(fts) }
        var n = 0
        while let ent = fts_read(fts) {
            n += 1
            if n % 512 == 0, Task.isCancelled || cancel?.isSet == true { out.isComplete = false; break }
            switch Int32(ent.pointee.fts_info) {
            case FTS_D:
                if let s = ent.pointee.fts_statp, s.pointee.st_dev != st.st_dev { out.mounts += 1 }
            case FTS_F:
                if let s = ent.pointee.fts_statp {
                    out.add(s.pointee, links: &links, isView: strcmp(FinderView.name, UnsafeRawPointer(ent).advanced(by: MemoryLayout<FTSENT>.offset(of: \.fts_name)!).assumingMemoryBound(to: CChar.self)) == 0)
                }
            case FTS_DNR, FTS_ERR, FTS_NS:
                // EDEADLK: içeriği iCloud'da olan klasör; indirmeden okunamaz ve burada yer kaplamaz.
                if ent.pointee.fts_errno == EDEADLK { out.cloudOnly += 1 } else if ent.pointee.fts_errno != ENOENT { out.unreadable += 1 }
            default: break
            }
        }
        return out
    }

    public static func modificationDate(of url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
}

/// Finder bir klasör açılınca bu dosyayı kendisi yazar; içerik değişikliği sayılmaz, yalnızca boyutu eklenir.
enum FinderView {
    static let name = ".DS_Store"
}

extension SizeResult {
    mutating func add(_ st: stat, links: inout Set<UInt64>, isView: Bool = false) {
        if st.st_nlink > 1, !links.insert(UInt64(st.st_ino)).inserted { return }
        bytes += Int64(st.st_blocks) * 512
        if isView { return }
        files += 1
        if st.st_flags & UInt32(SF_DATALESS) != 0 { cloudOnly += 1 }
        let modified = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
        if newest.map({ modified > $0 }) ?? true { newest = modified }
    }
}

public enum CloudFiles {
    /// Taramanın iCloud'daki dosyaları indirmesini engeller; süreç başında bir kez çağrılır.
    public static func neverDownloadDuringScans() {
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }
}
