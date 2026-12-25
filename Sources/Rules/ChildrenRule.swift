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
    var knownApps = false

    var categories: Set<FindingCategory> { [category] }

    func scan(_ context: RuleContext) -> [Finding] {
        let dir = context.home.appendingPathComponent(relativeDirectory, isDirectory: true)
        return Parallel.map(context.log.children(of: dir, category)) { url, cancel in
            guard !excluding.contains(url.lastPathComponent) else { return [] }
            let size = DirectorySizer.measure(url, cancel: cancel)
            context.log.record(size, category)
            guard size.bytes > 0 else { return [] }
            return [Finding(url: url, size: size.bytes, category: category, confidence: confidence,
                            reason: reason, lastModified: DirectorySizer.modificationDate(of: url),
                            impact: (knownApps ? KnownApps.impact(forCacheAt: url) : nil) ?? impact,
                            fileCount: size.files)]
        }
    }
}
