import Foundation

/// Uygulama verisi tek parçadır; istisna, uygulamanın kendisinin yeniden oluşturduğu şu önbellek klasörleridir.
/// Liste tam adla eşleşir: yanlarındaki ayar, oturum ve sohbet klasörlerine kural da geçit de dokunmaz.
public enum AppCache {
    /// `Library/Application Support` altındaki Electron uygulamaları. Adlar Electron ve Chromium'un oturum önbellekleri
    /// (http, kod ve GPU) ile VS Code'un `CachedData` ve `CachedExtensionVSIXs` klasörleridir. `Service Worker`, `Local Storage`,
    /// `IndexedDB`, `User` ve `Backups` bilerek yoktur.
    public static let electron: [String: [String]] = [
        "Slack": chromium,
        "Code": chromium + editor,
        "Cursor": chromium + editor,
    ]
    private static let chromium = ["Cache", "Code Cache", "GPUCache"]
    private static let editor = ["CachedData", "CachedExtensionVSIXs"]

    private static let electronKeys = Dictionary(uniqueKeysWithValues: electron.map { ($0.key.lowercased(), Set($0.value.map { $0.lowercased() })) })

    /// Ev klasörüne göre, küçük harfe çevrilmiş yol parçaları.
    static func contains(_ rel: [String]) -> Bool {
        guard rel.count > 3, rel[0] == "library" else { return false }
        switch rel[1] {
        case "application support": return rel.count == 4 && electronKeys[rel[2]]?.contains(rel[3]) == true
        // Apple, File System Programming Guide: uygulama `Library/Caches` içindekileri yeniden oluşturabilmelidir.
        case "containers": return rel.count == 7 && Array(rel[3...5]) == ["data", "library", "caches"]
        default: return false
        }
    }
}
