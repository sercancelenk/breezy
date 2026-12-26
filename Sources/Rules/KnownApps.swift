import Foundation
import CleanerCore

/// Önbellek klasörünü adından tam eşleşmeyle tanır ve silmenin etkisini bilinen bir notla verir.
/// Listede olmayan her şey "tanınmıyor" sayılır ve önerilmez.
enum KnownApps {
    private struct Entry {
        let names: Set<String>
        let impact: Impact
    }

    private static func e(_ names: [String], _ r: Regeneration, _ k: Risk, _ note: String) -> Entry {
        Entry(names: Set(names.map(PathKey.foldName)), impact: Impact(regeneration: r, risk: k, note: note))
    }

    private static let browserNote = "Site önbelleği yeniden dolar; sayfalar ilk ziyarette yavaş yüklenir. Parola ve oturumlar etkilenmez."
    /// Yerel geçmiş bu klasördedir: commit edilmemiş eski sürümler başka yerde yoktur.
    static let ide = Impact(regeneration: .never, risk: .high,
        note: "IDE indeksleri yeniden oluşur, ama yerel geçmiş (Local History) de burada: commit etmediğin eski sürümler geri gelmez.")

    private static let entries: [Entry] = [
        e(["com.apple.Safari", "com.apple.SafariTechnologyPreview"], .automatic, .low, browserNote),
        e(["Firefox", "org.mozilla.firefox"], .automatic, .low, browserNote),
        e(["Microsoft Edge", "com.microsoft.edgemac"], .automatic, .low, browserNote),
        e(["BraveSoftware", "com.brave.Browser"], .automatic, .low, browserNote),
        e(["com.google.Chrome"], .automatic, .low, browserNote),
        e(["Spotify", "com.spotify.client"], .automatic, .medium,
          "Çevrimdışı indirilen şarkılar da silinebilir; yeniden indirmen gerekir."),
        e(["Slack", "com.tinyspeck.slackmacgap"], .automatic, .low,
          "Medya ve çalışma alanı önbelleği yeniden iner; oturum açık kalır."),
        e(["discord", "com.hnc.Discord"], .automatic, .low, "Medya önbelleği yeniden iner; oturum açık kalır."),
        e(["com.microsoft.VSCode"], .automatic, .low, "Düzenleyici önbelleği yeniden oluşur; ayarlar ve projeler etkilenmez."),
        e(["com.apple.dt.Xcode"], .automatic, .low, "Xcode indekslerini yeniden oluşturur; ilk açılışta yavaşlık olur."),
        e(["CocoaPods"], .manual, .low, "`pod install` paketleri yeniden indirir; çevrimdışıyken derleme başarısız olabilir."),
        e(["org.swift.swiftpm"], .manual, .low, "Swift paketleri ilk derlemede yeniden iner; çevrimdışıyken derleme başarısız olabilir."),
        e(["go-build"], .automatic, .low, "Go derleme önbelleği; sonraki derleme ilk seferde uzun sürer."),
        e(["pip"], .manual, .low, "Python paketleri bir sonraki kurulumda yeniden indirilir."),
        e(["Yarn", "pnpm", "npm"], .manual, .low, "Paketler bir sonraki kurulumda yeniden indirilir."),
        e(["pypoetry"], .manual, .high,
          "Poetry'nin sanal ortamları burada: silinirse projeler `poetry install` çalıştırana kadar açılmaz."),
        e(["ms-playwright"], .manual, .medium,
          "Test tarayıcıları `npx playwright install` ile yeniden indirilmeli; o zamana kadar UI testleri çalışmaz."),
    ]

    static func impact(forCacheNamed name: String) -> Impact? {
        let name = PathKey.foldName(name)
        if name == "jetbrains" || name.hasPrefix("com.jetbrains.") { return ide }
        if name == "google" { return entries.first { $0.names.contains("com.google.chrome") }?.impact }
        if name.hasSuffix(".shipit") {
            return Impact(regeneration: .automatic, risk: .minimal,
                          note: "Uygulama güncellemesinin indirme kalıntısı; gerekirse yeniden iner.")
        }
        return entries.first { $0.names.contains(name) }?.impact
    }

    /// `~/.cache` altındaki klasörler. Belgelerine göre hiçbiri habersiz silinecek türden değil, o yüzden yalnızca açıklanır.
    private static let homeCaches: [Entry] = [
        e(["huggingface"], .manual, .medium, "İndirdiğin yapay zekâ modelleri; yeniden indirmek saatler sürebilir, çevrimdışı çalışan araçlar durur."),
        e(["uv"], .manual, .medium, "uv, önbelleğinin elle silinmesini önermiyor; `uv cache clean` aynı işi güvenle yapar."),
        e(["pre-commit"], .automatic, .medium, "Kancaların ortamları bir sonraki commit'te yeniden kurulur; internet yoksa commit takılır."),
        e(["puppeteer"], .manual, .medium, "Test tarayıcıları `npx puppeteer browsers install` ile yeniden indirilmeli."),
    ]

    static func impact(forHomeCacheNamed name: String) -> Impact? {
        homeCaches.first { $0.names.contains(PathKey.foldName(name)) }?.impact
    }

    /// `Google` klasöründe Android Studio da olabilir; o zaman içinde yerel geçmiş vardır.
    static func impact(forCacheAt url: URL) -> Impact? {
        if PathKey.foldName(url.lastPathComponent) == "google" {
            let kids = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            if kids.contains(where: { PathKey.foldName($0).hasPrefix("androidstudio") }) { return ide }
        }
        return impact(forCacheNamed: url.lastPathComponent)
    }
}
