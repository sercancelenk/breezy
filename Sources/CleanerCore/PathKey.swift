import Foundation

/// Aynı yeri gösteren farklı yazımları (harf büyüklüğü, sembolik bağlantı, Unicode biçimi) eşitleyen yol anahtarı.
/// Harf duyarlı bir diskte fazladan eşleşebilir; koruma amaçlı kullanıldığı için güvenli taraf budur.
public struct PathKey: Hashable, Sendable {
    public let components: [String]

    /// Var olan en uzun ön eki diskte çözer; kalanı olduğu gibi ekler.
    public init(_ url: URL) {
        var head = url.standardizedFileURL.path
        var tail: [String] = []
        while head != "/" {
            if let real = realpath(head, nil) {
                head = String(cString: real)
                free(real)
                break
            }
            tail.insert((head as NSString).lastPathComponent, at: 0)
            head = (head as NSString).deletingLastPathComponent
        }
        components = Self.fold(head) + tail.map(Self.foldName)
    }

    /// Öğenin kendi yeri: son parça bir bağlantıysa takip edilmez.
    public init(placeOf url: URL) {
        let url = url.standardizedFileURL
        components = PathKey(url.deletingLastPathComponent()).components + [Self.foldName(url.lastPathComponent)]
    }

    public init(path: String) { self.init(URL(fileURLWithPath: path)) }

    /// Kendisi ya da altında mı?
    public func isInside(_ other: PathKey) -> Bool {
        components.count >= other.components.count && components.starts(with: other.components)
    }

    public static func foldName(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }

    private static func fold(_ path: String) -> [String] {
        path.split(separator: "/").map { foldName(String($0)) }
    }
}

/// Diskteki kimlik: aynı yolda sonradan oluşan başka bir öğeyi ayırt eder.
public struct FileIdentity: Hashable, Sendable, Codable {
    public let device: Int64
    public let inode: UInt64

    public init(device: Int64, inode: UInt64) { self.device = device; self.inode = inode }

    /// Bağlantıyı takip etmez; öğe yoksa nil.
    public init?(of url: URL) {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        self.init(device: Int64(st.st_dev), inode: UInt64(st.st_ino))
    }
}

/// Tekrarları ayıklamak için: klasörler diskteki kimliğiyle, dosyalar yoluyla eşleşir.
/// Harf duyarlı diskte `Projects` ve `projects` böylece ayrı kalır.
public enum DiskItemKey: Hashable, Sendable {
    case directory(FileIdentity)
    case path(PathKey)

    public init(_ url: URL) {
        var st = stat()
        if stat(url.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR {
            self = .directory(FileIdentity(device: Int64(st.st_dev), inode: UInt64(st.st_ino)))
        } else {
            self = .path(PathKey(url))
        }
    }
}
