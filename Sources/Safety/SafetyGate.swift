import Foundation
import CleanerCore

/// Silmenin zorunlu geçidi. Korunan ve hariç tutulan yerler iki yönde de korunur: öğe onların içindeyse
/// ya da onlar öğenin içindeyse silme reddedilir.
public struct SafetyGate: Sendable {
    public enum Denial: Equatable, Sendable {
        case outsideHome, protectedRoot, protected, containsProtected(String)
        case excluded, containsExcluded(String), insidePackage, repositoryHistory, otherVolume

        public var message: String {
            switch self {
            case .outsideHome: "Ev klasörünün dışında."
            case .protectedRoot: "Ana klasörler silinemez; içinden seçebilirsin."
            case .protected: "macOS'in ya da kişisel verilerinin korunan bir yeri."
            case .containsProtected(let name): "İçinde korunan bir yer var: \(name)."
            case .excluded: "Hariç tuttuğun bir yer."
            case .containsExcluded(let name): "İçinde hariç tuttuğun bir yer var: \(name)."
            case .insidePackage: "Bir bütünün parçası; tek başına silinirse gerisi bozulur."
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
    private let excluded: [(key: PathKey, name: String)]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, excludedPaths: Set<String> = []) {
        self.home = home
        homeKey = PathKey(home)
        homeDevice = FileIdentity(of: home.resolvingSymlinksInPath())?.device
        excluded = excludedPaths.sorted().map { (PathKey(path: $0), ($0 as NSString).lastPathComponent) }
    }

    public func excluding(_ paths: Set<String>) -> SafetyGate {
        paths.isEmpty ? self : SafetyGate(home: home, excludedPaths: paths)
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
    private static let backups = ["library", "application support", "mobilesync", "backup"]

    private static func keys(_ paths: [String]) -> Set<[String]> {
        Set(paths.map { $0.split(separator: "/").map { PathKey.foldName(String($0)) } })
    }

    public func isAllowed(_ url: URL) -> Bool { denial(for: url) == nil }

    /// Silinemiyorsa nedeni; silinebilirse nil.
    public func denial(for url: URL) -> Denial? {
        let key = PathKey(url)
        guard key.isInside(homeKey), key != homeKey else { return .outsideHome }
        let rel = Array(key.components.dropFirst(homeKey.components.count))
        if Self.exactProtected.contains(rel) { return .protectedRoot }
        for s in Self.subtreeProtected {
            if rel.starts(with: s) { return .protected }
            if s.starts(with: rel) { return .containsProtected(s.last ?? "") }
        }
        if rel.contains(".git") { return .repositoryHistory }
        if rel.starts(with: Self.backups), rel.count > Self.backups.count + 1 { return .insidePackage }
        if rel.dropLast().contains(where: FilePackage.isKnown) { return .insidePackage }
        for e in excluded {
            if key.isInside(e.key) { return .excluded }
            if e.key.isInside(key) { return .containsExcluded(e.name) }
        }
        if let homeDevice, let device = FileIdentity(of: url)?.device, device != homeDevice { return .otherVolume }
        return nil
    }
}
