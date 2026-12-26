import Foundation
import CleanerCore
import DiskScanner

/// Paket yöneticilerinin ev klasöründeki ortak önbellekleri. Ayar ve parola dosyaları (gradle.properties, settings.xml,
/// credentials.toml) bu klasörlerin dışındadır; kural yalnızca adı verilen alt klasörü tanır.
struct DevCacheRule: Rule {
    struct Entry: Sendable {
        let path: String
        let reason: String
        let impact: Impact
        /// Aynı aracı gösteren yollar: biri yakın zamanda değiştiyse hiçbiri önerilmez.
        var tool = ""
        /// Yalnızca kendi dosyalarının tarihine bakılan ek izler.
        var traces: [String] = []
        /// Doluysa öğe her zaman elle seçilir.
        var caution: String?
    }

    static let quietDays = 30
    private static let offline = "Paketler ilk derlemede yeniden iner; internet ya da şirket ağı gerekir."

    static let standard: [Entry] = [
        // Gradle User Manual, "Gradle-managed directories": caches ve wrapper/dists; Gradle ikisini de kendisi temizler ve yeniden kurar.
        .init(path: ".gradle/caches", reason: "Gradle'ın indirdiği bağımlılıklar ve derleme önbelleği",
              impact: Impact(regeneration: .automatic, risk: .low, note: offline), tool: "gradle"),
        .init(path: ".gradle/wrapper/dists", reason: "Gradle Wrapper'ın indirdiği Gradle sürümleri",
              impact: Impact(regeneration: .automatic, risk: .low, note: "Projenin istediği Gradle sürümü ilk derlemede yeniden iner."), tool: "gradle"),
        // Cargo Book, "Cargo Home": önbelleğin her parçası silinebilir, Cargo eksikleri yeniden indirir.
        .init(path: ".cargo/registry", reason: "Cargo'nun indirdiği paketler",
              impact: Impact(regeneration: .automatic, risk: .low, note: offline), tool: "cargo", traces: [".cargo"]),
        .init(path: ".cargo/git", reason: "Cargo'nun git'ten indirdiği paketler",
              impact: Impact(regeneration: .automatic, risk: .low, note: offline), tool: "cargo", traces: [".cargo"]),
        // npm docs, "npm cache": `_cacache` yalnızca önbellektir, kendini onarır.
        .init(path: ".npm/_cacache", reason: "npm indirme önbelleği",
              impact: Impact(regeneration: .automatic, risk: .minimal, note: "Paketler bir sonraki kurulumda yeniden iner; kurulu projeler etkilenmez."), tool: "npm"),
        // libnpmexec: npx kurduğu aracı buradan çalıştırır; açık bir araç o anda bozulur.
        .init(path: ".npm/_npx", reason: "`npx` ile çalıştırılan araçlar",
              impact: Impact(regeneration: .automatic, risk: .medium, note: "Araçlar bir sonraki `npx` çalışmasında yeniden iner."),
              caution: "Şu an çalışan bir araç buradan çalışıyor olabilir."),
        // Maven "Introduction to Repositories": inenler ve yalnızca yerelde kurulanlar aynı klasördedir.
        .init(path: ".m2/repository", reason: "Maven yerel deposu",
              impact: Impact(regeneration: .manual, risk: .high,
                             note: "İnen paketler yeniden iner, ama `mvn install` ile yalnızca bu Mac'e kurduğun paketler geri gelmez."),
              caution: "Yalnızca bu Mac'te bulunan paketlerin olabilir."),
        // pnpm docs, "Global Virtual Store": projelerin node_modules klasörü bu depoya bağlantı olabilir.
        .init(path: "Library/pnpm/store", reason: "pnpm paket deposu",
              impact: Impact(regeneration: .manual, risk: .medium, note: "Projeler `pnpm install` ister. Kullanılmayanları ayıklamak için `pnpm store prune` daha güvenli."),
              caution: "Projelerin bu depoya bağlı çalışıyor olabilir."),
        // Go Modules Reference, "go clean -modcache": klasörler salt okunurdur, elle silmek takılır.
        .init(path: "go/pkg/mod", reason: "Go'nun indirdiği modüller",
              impact: Impact(regeneration: .automatic, risk: .low, note: "Modüller ilk derlemede yeniden iner; internet gerekir."),
              caution: "Go bu klasörü salt okunur tutar, Çöp Kutusu boşalırken takılabilir. Terminalde `go clean -modcache` aynı işi yapar."),
    ]

    var entries = Self.standard
    var categories: Set<FindingCategory> { [.devCache] }

    func scan(_ context: RuleContext) -> [Finding] {
        let measured = Parallel.map(entries) { e, cancel in
            [(e, DirectorySizer.measure(context.home.appendingPathComponent(e.path, isDirectory: true), cancel: cancel))]
        }
        var activity: [String: Activity] = [:]
        for (e, size) in measured where !e.tool.isEmpty {
            var seen = Activity()
            seen.add(size.newest)
            seen.isComplete = size.isComplete && size.unreadable == 0
            for t in e.traces { seen.add(Activity.look(at: context.home.appendingPathComponent(t, isDirectory: true))) }
            activity[e.tool, default: Activity()].add(seen)
        }
        return measured.compactMap { e, size in
            context.log.record(size, .devCache)
            guard size.bytes > 0 else { return nil }
            let url = context.home.appendingPathComponent(e.path, isDirectory: true)
            let seen = activity[e.tool]
            let last = seen?.newest, days = last.map { Age.days(from: $0, to: context.now) }
            var caution = e.caution, quiet: Quiet?
            if caution == nil {
                if let last, let days, days >= Self.quietDays, seen?.isComplete == true {
                    quiet = Quiet(place: url, since: last)
                } else {
                    caution = days.flatMap { $0 < Self.quietDays ? $0 : nil }
                        .map { "Yakın zamanda kullanılmış: son değişiklik \(Age.ago($0)). Silersen sonraki derleme her şeyi yeniden indirir." }
                        ?? "Bazı yerleri okuyamadık; en son ne zaman kullanıldığını bilmiyoruz."
                }
            }
            return Finding(url: url, size: size.bytes, category: .devCache, confidence: quiet == nil ? .medium : .high,
                           reason: e.reason + (quiet == nil ? "" : " · \(days ?? 0) gündür değişmedi"), lastModified: last ?? size.newest,
                           impact: e.impact, caution: caution, fileCount: size.files, newest: size.newest, quiet: quiet)
        }
    }
}
