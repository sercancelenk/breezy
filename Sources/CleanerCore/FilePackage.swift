import Foundation

/// Finder'da tek dosya gibi duran klasörler: içinden bir parça silmek bütünü bozar.
public enum FilePackage {
    static let extensions: Set<String> = [
        "app", "photoslibrary", "migratedphotolibrary", "aplibrary", "sparsebundle", "vmwarevm", "pvm", "utm",
        "framework", "bundle", "plugin", "xcarchive", "fcpbundle", "imovielibrary", "tvlibrary", "musiclibrary",
        "logicx", "band", "lrdata", "lrlibrary", "rtfd", "pages", "numbers", "key", "backupdb",
    ]

    public static func isKnown(name: String) -> Bool {
        extensions.contains((name as NSString).pathExtension.lowercased()) && !isBundleIdentifier(name)
    }

    /// `com.apple.iWork.Pages` bir paket değil, uygulama kimliğidir.
    static func isBundleIdentifier(_ name: String) -> Bool {
        let parts = name.split(separator: ".")
        return parts.count >= 3 && ["com", "org", "net", "io", "group"].contains(parts[0].lowercased())
    }

    /// Git deposunun iç klasörü ya da çıplak (bare) depo: içinden bir parça silmek geçmişi bozar.
    public static func isGitStore(_ url: URL) -> Bool {
        url.lastPathComponent == ".git" || ["HEAD", "objects", "refs"].allSatisfy {
            FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path)
        }
    }

    /// Uzantı listede yoksa macOS'e sorar; uzantısız klasörler için disk erişimi yapmaz.
    public static func isPackage(_ url: URL) -> Bool {
        if isKnown(name: url.lastPathComponent) { return true }
        guard !url.pathExtension.isEmpty else { return false }
        return (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
    }
}
