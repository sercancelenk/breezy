import Foundation
import Testing
import TestSupport
import DiskScanner
@testable import Rules

/// Eski ve yeni gezginin süresi; aynı klasörde üçer koşunun ortancası.
@Test func benchOldAgainstNewWalker() throws {
    let t = try TempDir(); defer { t.remove() }
    let fm = FileManager.default
    for d in 0..<400 {
        let dir = t.url.appendingPathComponent(d < 320 ? "Documents/dev/m\(d / 20)/p\(d)" : "k\(d % 8)/p\(d)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for f in 0..<100 { fm.createFile(atPath: dir.path + "/f\(f)", contents: Data(count: 600)) }
    }
    func median(_ run: () -> Void) -> Double {
        (0..<3).map { _ in let c = ContinuousClock(); return c.measure(run) }.map { Double($0.components.attoseconds) / 1e15 + Double($0.components.seconds) * 1000 }.sorted()[1]
    }
    let old = median { _ = LargeItemsRule().scan(RuleContext(home: t.url, largeThreshold: 1_000_000)) }
    let new = median { _ = HomeScanner().scan(home: t.url) }
    print("[bench] 40.000 dosya: eski \(Int(old)) ms, yeni \(Int(new)) ms")
    #expect(new < old * 1.1)
}
