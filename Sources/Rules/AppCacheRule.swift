import Foundation
import CleanerCore
import DiskScanner
import Safety

/// Uygulamaların kendi veri klasörlerinin içinde duran önbellekleri. Yalnızca `AppCache`in tanıdığı yerlere bakılır;
/// yanlarındaki ayar, oturum ve sohbet dosyaları listelenmez ve güvenlik geçidinden geçmez.
struct AppCacheRule: Rule {
    static let minBytes: Int64 = 1_000_000
    /// Kum havuzundaki uygulamaların küçük önbellekleri listeyi doldurmasın.
    static let minContainerBytes: Int64 = 10_000_000

    var categories: Set<FindingCategory> { [.cache] }

    func scan(_ context: RuleContext) -> [Finding] {
        let support = context.home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let electron = AppCache.electron.sorted { $0.key < $1.key }.flatMap { app, dirs in
            dirs.map { (support.appendingPathComponent(app + "/" + $0, isDirectory: true), app) }
        }
        let known = Parallel.map(electron) { item, cancel -> [Finding] in
            let (url, app) = item
            return finding(url, atLeast: Self.minBytes, context, cancel, "\(app) önbelleği",
                    Impact(regeneration: .automatic, risk: .low, note: "\(app) bunları kendisi yeniden oluşturur; ayarların, oturumun ve eklentilerin etkilenmez."))
        }
        let containers = context.home.appendingPathComponent("Library/Containers", isDirectory: true)
        // Apple'ın kendi uygulamaları korunur; kum havuzu kimliği `com.apple.` ile başlar.
        let boxed = context.log.children(of: containers, .cache).filter { !PathKey.foldName($0.lastPathComponent).contains("com.apple.") }
        let sandboxed = Parallel.map(boxed) { box, cancel -> [Finding] in
            let impact = KnownApps.impact(forCacheNamed: box.lastPathComponent) ?? .genericCache
            return context.log.children(of: box.appendingPathComponent("Data/Library/Caches", isDirectory: true), .cache).flatMap {
                finding($0, atLeast: Self.minContainerBytes, context, cancel, "Uygulama önbelleği (\(box.lastPathComponent))", impact)
            }
        }
        return known + sandboxed
    }

    private func finding(_ url: URL, atLeast floor: Int64, _ context: RuleContext, _ cancel: CancelFlag, _ reason: String, _ impact: Impact) -> [Finding] {
        let size = DirectorySizer.measure(url, cancel: cancel)
        context.log.record(size, .cache)
        guard size.bytes >= floor else { return [] }
        return [Finding(url: url, size: size.bytes, category: .cache, confidence: .high, reason: reason,
                        lastModified: size.newest, impact: impact, fileCount: size.files, newest: size.newest)]
    }
}

/// JetBrains IDE'lerinin sürüm klasörleri. Yerel geçmiş de burada olduğundan hiçbiri önerilmez;
/// ama yenisi kurulmuş eski sürüm ayrı görünür ve elle seçilebilir.
struct JetBrainsRule: Rule {
    var categories: Set<FindingCategory> { [.cache] }

    func scan(_ context: RuleContext) -> [Finding] {
        let dir = context.home.appendingPathComponent("Library/Caches/JetBrains", isDirectory: true)
        let children = context.log.children(of: dir, .cache)
        var newest: [String: String] = [:]
        for (product, version) in children.compactMap({ Self.parse($0.lastPathComponent) }) {
            if let v = newest[product], v.compare(version, options: .numeric) != .orderedAscending { continue }
            newest[product] = version
        }
        let latest = newest
        return Parallel.map(children) { url, cancel in
            let size = DirectorySizer.measure(url, cancel: cancel)
            context.log.record(size, .cache)
            guard size.bytes > 0 else { return [] }
            var reason = "IDE önbelleği; yerel geçmişi de tutuyor"
            if let (product, version) = Self.parse(url.lastPathComponent), let last = latest[product], last != version {
                reason = "Eski sürümden kalma: \(product) \(last) de var. Yerel geçmişi de tutuyor"
            }
            return [Finding(url: url, size: size.bytes, category: .cache, confidence: .high, reason: reason, lastModified: size.newest,
                            impact: KnownApps.ide, fileCount: size.files, newest: size.newest)]
        }
    }

    /// `IntelliJIdea2026.2` → (IntelliJIdea, 2026.2); JetBrains "Directories used by the IDE".
    static func parse(_ name: String) -> (product: String, version: String)? {
        guard let start = name.firstIndex(where: \.isNumber), start != name.startIndex else { return nil }
        let version = name[start...]
        guard version.split(separator: ".").count == 2, version.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        return (String(name[..<start]), String(version))
    }
}
