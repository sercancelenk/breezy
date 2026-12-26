import Foundation
import CleanerCore
import DiskScanner

/// Downloads içindeki kurulum/imaj dosyaları (dmg, pkg, iso, ipsw). Uzantıya bakar, içeriğe değil.
struct InstallersRule: Rule {
    static let extensions: Set<String> = ["dmg", "pkg", "iso", "ipsw"]

    var categories: Set<FindingCategory> { [.installers] }

    func scan(_ context: RuleContext) -> [Finding] {
        let dir = context.home.appendingPathComponent("Downloads", isDirectory: true)
        _ = context.log.children(of: dir, .installers)
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles]) else { return [] }
        var out: [Finding] = []
        for case let url as URL in e {
            if Task.isCancelled { break }
            guard Self.extensions.contains(url.pathExtension.lowercased()) else { continue }
            let size = DirectorySizer.measure(url)
            guard size.bytes > 0 else { continue }
            // Dosyanın kendi tarihi üreticisinden gelir; ne zamandır burada durduğunu klasöre eklenme tarihi söyler.
            let added = context.dateAdded(url), days = added.map { Age.days(from: $0, to: context.now) }
            out.append(Finding(url: url, size: size.bytes, category: .installers,
                               confidence: days ?? 0 > 30 ? .medium : .low,
                               reason: "Kurulum/imaj dosyası; genelde bir kez kullanılır" + (days.map { " · \(Age.ago($0)) eklendi" } ?? ""),
                               lastModified: added ?? DirectorySizer.modificationDate(of: url),
                               impact: Impact(regeneration: .manual, risk: .low,
                                              note: "Kaynağından yeniden indirilebilir; uygulama zaten kurulduysa gerekmez."),
                               newest: size.newest))
        }
        return out
    }
}
