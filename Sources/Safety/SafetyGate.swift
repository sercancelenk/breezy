import Foundation
import CleanerCore

/// Silmenin zorunlu geçidi. Korunan ve hariç tutulan yerler iki yönde de korunur: öğe onların içindeyse
/// ya da onlar öğenin içindeyse silme reddedilir.
public struct SafetyGate: Sendable {
    public enum Denial: Equatable, Sendable {
        case outsideHome, protectedRoot, protected, containsProtected(String)
        case excluded, containsExcluded(String), insidePackage, insideAppData, repositoryHistory, otherVolume

        public var message: String {
            switch self {
            case .outsideHome: "Ev klasörünün dışında."
            case .protectedRoot: "Ana klasörler silinemez; içinden seçebilirsin."
            case .protected: "macOS'in ya da kişisel verilerinin korunan bir yeri."
            case .containsProtected(let name): "İçinde korunan bir yer var: \(name)."
            case .excluded: "Hariç tuttuğun bir yer."
            case .containsExcluded(let name): "İçinde hariç tuttuğun bir yer var: \(name)."
            case .insidePackage: "Bir bütünün parçası; tek başına silinirse gerisi bozulur."
            case .insideAppData: "Bir uygulamanın verisinin parçası; tek başına silinirse uygulama bozulabilir."
            case .repositoryHistory: "Git deposunun geçmişi; tek başına silinirse proje bozulur."
            case .otherVolume: "Başka bir diskte ya da bağlı bir birimde."
            }
        }

        /// Öğenin kendisi değil, içindeki bir yer korunuyor.
        public var isAboutContents: Bool {
            switch self {
            case .containsProtected, .containsExcluded: true
            default: false
            }
        }
    }

    public let home: URL
    private let homeKey: PathKey
    private let homeDevice: Int64?
    public let excludedPaths: Set<String>
    private let excluded: [(key: PathKey, name: String)]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, excludedPaths: Set<String> = []) {
        self.home = home
        homeKey = PathKey(home)
        homeDevice = FileIdentity(of: home.resolvingSymlinksInPath())?.device
        self.excludedPaths = excludedPaths
        excluded = excludedPaths.sorted().map { (PathKey(path: $0), ($0 as NSString).lastPathComponent) }
    }

    public func excluding(_ paths: Set<String>) -> SafetyGate {
        paths.isSubset(of: excludedPaths) ? self : SafetyGate(home: home, excludedPaths: excludedPaths.union(paths))
    }

    /// Kendisi silinemez, içindekiler silinebilir.
    private static let exactProtected: Set<[String]> = keys([
        "Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Public", "Applications", "Library",
        "Library/Caches", "Library/Logs", "Library/Application Support", "Library/Containers",
        "Library/Group Containers", "Library/Developer", "Library/Application Support/MobileSync",
        "Library/Application Support/MobileSync/Backup", ".Trash", ".config",
    ])
    /// Kendisi de içindekiler de silinemez.
    private static let subtreeProtected: Set<[String]> = keys([
        ".ssh", ".gnupg", ".aws", ".kube", "Library/Keychains", "Library/Mobile Documents", "Library/CloudStorage",
        "Library/Messages", "Library/Mail", "Library/Calendars", "Library/Accounts", "Library/Photos",
        "Library/Safari", "Library/Cookies", "Library/Preferences", "Library/Application Support/AddressBook",
        "Library/Application Support/CleanerApp",
    ])
    /// Her uygulamanın verisi tek parçadır: bütün olarak seçilebilir, içinden parça silinemez. Tek istisna `AppCache`.
    private static let appData: Set<[String]> = keys(["Library/Containers", "Library/Group Containers", "Library/Application Support"])
    private static let backups = ["library", "application support", "mobilesync", "backup"]

    private static func keys(_ paths: [String]) -> Set<[String]> {
        Set(paths.map { $0.split(separator: "/").map { PathKey.foldName(String($0)) } })
    }

    public func isAllowed(_ url: URL) -> Bool { denial(for: url) == nil }

    /// Silinemiyorsa nedeni; silinebilirse nil.
    public func denial(for url: URL) -> Denial? {
        // `..` içeren yolun nereye çıktığı bağlantılara göre değişir; hiçbir kural böyle yol üretmez.
        if url.path.split(separator: "/").contains("..") { return .outsideHome }
        let place = PathKey(placeOf: url), target = PathKey(url)
        if let d = denial(place, url) { return d }
        return target == place ? nil : denial(target, url)
    }

    private func denial(_ key: PathKey, _ url: URL) -> Denial? {
        guard key.isInside(homeKey), key != homeKey else { return .outsideHome }
        let rel = Array(key.components.dropFirst(homeKey.components.count))
        if Self.exactProtected.contains(rel) { return .protectedRoot }
        for s in Self.subtreeProtected {
            if rel.starts(with: s) { return .protected }
            if s.starts(with: rel) { return .containsProtected(s.last ?? "") }
        }
        if rel.contains(".git") { return .repositoryHistory }
        if Self.isBackup(rel) {
            if rel.count > Self.backups.count + 1 { return .insidePackage }
        } else if rel.count > 2, Self.appData.contains(Array(rel.prefix(2))) {
            // Apple'ın Notlar, Sesli Notlar, Anımsatıcılar gibi depoları.
            if rel[1] != "application support", rel[2].contains("com.apple.") { return .protected }
            if rel.count > 3, !AppCache.contains(rel) { return .insideAppData }
        }
        // Kum havuzu klasörünün adı uygulama kimliğidir; `com.ornek.app` macOS'e paket gibi görünür.
        if !AppCache.contains(rel), let d = partOfAWhole(url, depth: rel.count - 1) { return d }
        for e in excluded {
            if key.isInside(e.key) { return .excluded }
            if e.key.isInside(key) { return .containsExcluded(e.name) }
        }
        if let homeDevice, let device = FileIdentity(of: url)?.device, device != homeDevice { return .otherVolume }
        return nil
    }

    private static func isBackup(_ rel: [String]) -> Bool { rel.starts(with: backups) && rel.count > backups.count }

    /// Üst klasörlerden biri paket ya da çıplak git deposuysa öğe onun parçasıdır.
    private func partOfAWhole(_ url: URL, depth: Int) -> Denial? {
        var parent = url
        for _ in 0..<max(0, depth) {
            parent = parent.deletingLastPathComponent()
            if FilePackage.isPackage(parent) { return .insidePackage }
            if FilePackage.isGitStore(parent) { return .repositoryHistory }
        }
        return nil
    }
}
