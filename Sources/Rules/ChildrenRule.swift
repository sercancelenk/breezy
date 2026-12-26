import Foundation
import CleanerCore
import DiskScanner

struct ChildrenRule: Rule {
    let category: FindingCategory
    let relativeDirectory: String
    let excluding: Set<String>
    let confidence: Confidence
    let reason: String
    var impact: Impact = .routine
    /// Klasörü adından tanır; tanınmayana `impact` verilir.
    var known: @Sendable (URL) -> Impact? = { _ in nil }
    var minBytes: Int64 = 1

    var categories: Set<FindingCategory> { [category] }

    func scan(_ context: RuleContext) -> [Finding] {
        let dir = context.home.appendingPathComponent(relativeDirectory, isDirectory: true)
        return Parallel.map(context.log.children(of: dir, category)) { url, cancel in
            guard !excluding.contains(url.lastPathComponent) else { return [] }
            let size = DirectorySizer.measure(url, cancel: cancel)
            context.log.record(size, category)
            guard size.bytes >= minBytes else { return [] }
            let app = known(url)
            return [Finding(url: url, size: size.bytes, category: category, confidence: confidence,
                            reason: app?.regeneration == .never ? "Önbellek, ama geri gelmeyen veri de tutuyor" : reason,
                            lastModified: DirectorySizer.modificationDate(of: url),
                            impact: app ?? impact,
                            fileCount: size.files, newest: size.newest)]
        }
    }
}
