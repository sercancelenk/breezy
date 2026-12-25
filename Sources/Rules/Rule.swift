import Foundation
import CleanerCore

public struct RuleContext: Sendable {
    public let home: URL
    public let scanRoots: [URL]
    public let excludedPaths: Set<String>
    public let now: Date
    public let log: ScanLog

    public init(home: URL, scanRoots: [URL] = [], excludedPaths: Set<String> = [], now: Date = Date(),
                log: ScanLog = ScanLog()) {
        self.log = log
        self.home = home
        self.scanRoots = scanRoots
        self.excludedPaths = excludedPaths
        self.now = now
    }
}

public protocol Rule: Sendable {
    /// Bu kuralın üretebileceği kategoriler; kategori bazlı taramada ilgisiz kurallar çalıştırılmaz.
    var categories: Set<FindingCategory> { get }
    func scan(_ context: RuleContext) -> [Finding]
}

public extension Rule {
    var categories: Set<FindingCategory> { Set(FindingCategory.allCases) }
}
