import AppKit
import CleanerCore

public struct OpenApp: Sendable, Equatable {
    public let bundleID: String
    public let name: String
    public let bundlePath: String?

    public init(bundleID: String, name: String, bundlePath: String? = nil) {
        self.bundleID = bundleID; self.name = name; self.bundlePath = bundlePath
    }
}

/// Açık bir uygulamanın verisi altından çekilmez; önce kapatılması istenir.
public enum AppInUse {
    /// Klasör adı uygulama kimliğinden farklı olanlar.
    private static let owners: [String: [String]] = [
        "google": ["com.google.chrome", "com.google.android.studio"], "firefox": ["org.mozilla.firefox"],
        "mozilla": ["org.mozilla.firefox"], "bravesoftware": ["com.brave.browser"], "microsoft edge": ["com.microsoft.edgemac"],
        "spotify": ["com.spotify.client"], "slack": ["com.tinyspeck.slackmacgap"], "discord": ["com.hnc.discord"],
        "code": ["com.microsoft.vscode"], "docker desktop": ["com.docker.docker"], "com.docker.docker": ["com.electron.dockerdesktop"],
    ]
    private static let appFolders = [["library", "caches"], ["library", "application support"], ["library", "containers"],
                                     ["library", "group containers"]]

    /// Kullanıcının kapatabileceği uygulamalar; macOS'in arka plan süreçleri sayılmaz.
    public static func openApps() -> [OpenApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier, app.activationPolicy != .prohibited, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
            return OpenApp(bundleID: id, name: app.localizedName ?? id, bundlePath: app.bundleURL?.path)
        }
    }

    /// Öğeyi kullanan açık uygulama; yoksa nil. Loglar açık uygulamayla da silinebilir.
    public static func user(of f: Finding, home: URL, among apps: [OpenApp]) -> OpenApp? {
        if f.category == .logs { return nil }
        let place = PathKey(placeOf: f.url)
        if let app = apps.first(where: { $0.bundlePath.map { PathKey(path: $0).isInside(place) } ?? false }) { return app }
        let homeKey = PathKey(home)
        guard place.isInside(homeKey) else { return nil }
        let rel = Array(place.components.dropFirst(homeKey.components.count))
        if rel.starts(with: ["library", "developer"]) {
            return apps.first { ["com.apple.dt.Xcode", "com.apple.iphonesimulator"].contains($0.bundleID) }
        }
        guard rel.count > 2, appFolders.contains(Array(rel.prefix(2))) else { return nil }
        var folder = rel[2]
        if folder.hasSuffix(".shipit") { folder = String(folder.dropLast(7)) }
        return apps.first { owns($0, folder) }
    }

    private static func owns(_ app: OpenApp, _ folder: String) -> Bool {
        let id = PathKey.foldName(app.bundleID)
        if folder == "jetbrains" { return id.hasPrefix("com.jetbrains.") }
        return folder == id || folder == PathKey.foldName(app.name)
            // Grup klasörleri: "group.<kimlik>" ya da "<ekip>.<kimlik>".
            || folder.hasSuffix("." + id) || owners[folder]?.contains(id) == true
    }
}
