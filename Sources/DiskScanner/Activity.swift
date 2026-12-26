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

    /// Git'in HEAD, index ve günlük dosyaları gibi, projeyle çalışıldığını gösteren iç klasörler.
    public static let traces = [".git", ".git/logs", ".hg", ".svn", ".idea", ".vscode"]

    /// Projenin hızlı bakışı: kendi dosyaları ve çalışma izleri. Silmeden hemen önce yeniden sorulur.
    public static func around(_ project: URL) -> Activity {
        var out = look(at: project)
        for t in traces { out.add(look(at: project.appendingPathComponent(t, isDirectory: true))) }
        return out
    }
}
