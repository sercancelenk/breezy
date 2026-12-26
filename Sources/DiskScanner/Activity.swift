import Foundation

/// Bir yerin en son ne zaman değiştiği. Yalnızca adlara ve tarihlere bakılır, hiçbir dosya açılmaz.
/// Bir şeyi çalıştırmak iz bırakmayabilir; bu yüzden "kullanılmadı" değil, "değişmedi" demektir.
public struct Activity: Sendable, Equatable {
    private var seconds: Int?
    /// Okunamayan bir yer varsa yanlış: orada daha yeni bir değişiklik olabilir.
    public var isComplete = true

    public init() {}

    public var newest: Date? { seconds.map { Date(timeIntervalSince1970: TimeInterval($0)) } }

    public mutating func add(_ st: stat) { add(seconds: st.st_mtimespec.tv_sec) }

    public mutating func add(_ date: Date?) {
        if let date { add(seconds: Int(date.timeIntervalSince1970.rounded(.down))) }
    }

    public mutating func add(_ other: Activity) {
        if let s = other.seconds { add(seconds: s) }
        isComplete = isComplete && other.isComplete
    }

    private mutating func add(seconds s: Int) { if seconds.map({ s > $0 }) ?? true { seconds = s } }

    /// Klasörün kendi dosyaları; alt klasörlere inilmez.
    public static func look(at dir: URL) -> Activity {
        var out = Activity()
        guard let d = opendir(dir.path) else {
            if errno != ENOENT && errno != ENOTDIR { out.isComplete = false }
            return out
        }
        defer { closedir(d) }
        while let entry = readdir(d) {
            let name = UnsafeRawPointer(entry).advanced(by: MemoryLayout<dirent>.offset(of: \dirent.d_name)!)
                .assumingMemoryBound(to: CChar.self)
            var st = stat()
            guard fstatat(dirfd(d), name, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
                if errno != ENOENT { out.isComplete = false }
                continue
            }
            if st.st_mode & S_IFMT == S_IFREG, strcmp(name, FinderView.name) != 0 { out.add(st) }
        }
        return out
    }

    /// Projeyle çalışıldığını gösteren iç klasörler. Bütün içerikleri değil, HEAD, index ve günlük gibi üstteki dosyaları sorulur:
    /// git'in arka plandaki bakımı kullanım sayılmaz.
    public static func isTrace(_ name: String) -> Bool { [".git", ".hg", ".svn", ".idea", ".vscode"].contains(name) }

    public static func trace(at dir: URL) -> Activity {
        var out = look(at: dir)
        if dir.lastPathComponent == ".git" { out.add(look(at: dir.appendingPathComponent("logs", isDirectory: true))) }
        return out
    }

    /// Bu tarihten sonra değişen bir dosya ya da okunamayan bir yer var mı? İlk bulguda durur.
    public static func hasChanged(in place: URL, since: Date) -> Bool {
        var argv: [UnsafeMutablePointer<CChar>?] = [strdup(place.path), nil]
        defer { free(argv[0]) }
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return true }
        defer { fts_close(fts) }
        func isNewer(_ a: Activity) -> Bool { !a.isComplete || a.newest.map { $0 > since } ?? false }
        while let ent = fts_read(fts) {
            switch Int32(ent.pointee.fts_info) {
            case FTS_F:
                guard let st = ent.pointee.fts_statp, strcmp(entryName(ent), FinderView.name) != 0 else { continue }
                var one = Activity()
                one.add(st.pointee)
                if isNewer(one) { return true }
            case FTS_D:
                guard entryName(ent)[0] == 46, isTrace(String(cString: entryName(ent))) else { continue }
                fts_set(fts, ent, FTS_SKIP)
                if isNewer(trace(at: URL(fileURLWithPath: String(cString: ent.pointee.fts_path), isDirectory: true))) { return true }
            case FTS_DNR, FTS_ERR, FTS_NS: return true
            default: break
            }
        }
        return false
    }
}
