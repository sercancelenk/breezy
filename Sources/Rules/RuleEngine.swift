import Foundation
import CleanerCore
import Safety

public struct RuleEngine: Sendable {
    private let rules: [any Rule]

    public init(rules: [any Rule]) { self.rules = rules }

    static let backupRule = ChildrenRule(
        category: .backup, relativeDirectory: "Library/Application Support/MobileSync/Backup", excluding: [],
        confidence: .medium, reason: "iPhone/iPad yedeği",
        impact: Impact(regeneration: .never, risk: .high,
                       note: "Cihazında olmayan veriler yalnızca bu yedekte olabilir; silinirse geri gelmez."))

    public static func standard() -> RuleEngine {
        RuleEngine(rules: [
            backupRule, InstallersRule(),
            ChildrenRule(category: .cache, relativeDirectory: "Library/Caches", excluding: ["Homebrew", "JetBrains"],
                         confidence: .high, reason: "Uygulama önbelleği; uygulama yeniden oluşturur",
                         impact: .genericCache, known: KnownApps.impact(forCacheAt:)),
            JetBrainsRule(), AppCacheRule(),
            ChildrenRule(category: .logs, relativeDirectory: "Library/Logs", excluding: [],
                         confidence: .high, reason: "Log dosyaları",
                         impact: Impact(regeneration: .automatic, risk: .minimal,
                                        note: "Geçmiş hata ayıklama kayıtları kaybolur; uygulamalar normal çalışmaya devam eder.")),
            FixedPathsRule(category: .homebrew, entries: [
                .init(relativePath: "Library/Caches/Homebrew",
                      reason: "Homebrew indirme önbelleği; `brew cleanup` karşılığı", confidence: .high,
                      impact: Impact(regeneration: .automatic, risk: .minimal,
                                     note: "Kurulu paketler etkilenmez; yeniden kurulumda paketler tekrar indirilir.")),
            ]),
            DevArtifactRule(), DevCacheRule(),
            ChildrenRule(category: .devCache, relativeDirectory: ".cache", excluding: [],
                         confidence: .high, reason: "Araçların ev klasöründeki önbelleği",
                         impact: .genericCache, known: { KnownApps.impact(forHomeCacheNamed: $0.lastPathComponent) }, minBytes: 1_000_000),
            FixedPathsRule(category: .xcode, entries: [
                .init(relativePath: "Library/Developer/Xcode/DerivedData",
                      reason: "Xcode derleme çıktıları; yeniden üretilir", confidence: .high,
                      impact: Impact(regeneration: .automatic, risk: .low,
                                     note: "Projeler bir sonraki derlemede sıfırdan derlenir; ilk build uzun sürer.")),
                .init(relativePath: "Library/Developer/CoreSimulator/Caches",
                      reason: "Simulator önbelleği", confidence: .high,
                      impact: Impact(regeneration: .automatic, risk: .low,
                                     note: "Simulator açılışta önbelleği yeniden oluşturur.")),
                .init(relativePath: "Library/Developer/Xcode/iOS DeviceSupport",
                      reason: "Eski cihaz destek dosyaları; cihaz bağlanınca yeniden iner", confidence: .medium,
                      impact: Impact(regeneration: .manual, risk: .low,
                                     note: "Cihaz bir sonraki bağlanışta semboller yeniden iner; bu sırada cihaz hata ayıklaması bekler.")),
                .init(relativePath: "Library/Developer/Xcode/Archives",
                      reason: "Xcode arşivleri; yayınlanmış build'ler olabilir", confidence: .low,
                      impact: Impact(regeneration: .never, risk: .high,
                                     note: "Yeniden üretilemez: yayınlanmış sürümlerin dSYM sembolleri burada olabilir; silinirse çökme raporları çözümlenemez.")),
            ]),
        ])
    }

    public func covers(_ category: FindingCategory) -> Bool { rules.contains { $0.categories.contains(category) } }

    /// `categories` verilirse yalnızca bu kategorileri üretebilen kurallar çalışır ve sonuç bu kategorilerle sınırlanır.
    /// `onFinish`: bütün kuralları bitmiş kategoriler; yalnızca ilerlemeyi göstermek içindir, sonuç en sonda kesinleşir.
    public func scan(_ context: RuleContext, gate: SafetyGate, categories: Set<FindingCategory>? = nil,
                     onFinish: @Sendable (Set<FindingCategory>) -> Void = { _ in }) async -> [Finding] {
        let selected = categories.map { c in rules.filter { !$0.categories.isDisjoint(with: c) } } ?? rules
        let all = await withTaskGroup(of: (Int, [Finding]).self) { group in
            for (i, rule) in selected.enumerated() { group.addTask { (i, rule.scan(context)) } }
            var acc: [Finding] = [], running = Set(selected.indices)
            for await (i, r) in group {
                acc += r
                running.remove(i)
                let pending = running.reduce(into: Set<FindingCategory>()) { $0.formUnion(selected[$1].categories) }
                onFinish(selected.reduce(into: Set<FindingCategory>()) { $0.formUnion($1.categories) }.subtracting(pending))
            }
            return acc
        }
        var seen = Set<DiskItemKey>()
        let gate = gate.excluding(context.excludedPaths)
        let allowed: [Finding] = all.compactMap { f in
            guard categories?.contains(f.category) ?? true else { return nil }
            var f = f
            f.identity = FileIdentity(of: f.url)
            guard let denial = gate.denial(for: f.url) else { return f }
            // İçinde korunan bir yer olan öğe listede kalır; kullanıcı neden silinemediğini görür.
            guard denial.isAboutContents else { return nil }
            f.blockReason = denial.message
            return f
        }
        return Self.dropNested(allowed)
            // Aynı öğe iki kökten geldiyse temkinli olan kalır.
            .sorted { ($0.size, $0.caution == nil ? 0 : 1) > ($1.size, $1.caution == nil ? 0 : 1) }
            .filter { seen.insert(DiskItemKey($0.url)).inserted }
    }

    /// Başka bir bulgunun içinde kalan bulgular düşer; aksi halde aynı bayt iki kez sayılır.
    /// Silinemeyen üst öğenin içindekiler kalır, tek tek seçilebilirler.
    static func dropNested(_ findings: [Finding]) -> [Finding] {
        let parents = findings.filter { !$0.isBlocked }.map { $0.url.path + "/" }
        return findings.filter { f in !parents.contains { f.url.path.hasPrefix($0) } }
    }
}
