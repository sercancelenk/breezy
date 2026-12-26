import Foundation
import Testing
import TestSupport
import CleanerCore
import Safety
@testable import Rules

/// Aynı örnek klasör: 40 proje, ~40 bin dosya; ayrıca ~20 bin dosyalık ortak önbellekler.
@Test func bench() async throws {
    let t = try TempDir(); defer { t.remove() }
    let fm = FileManager.default, d = Data(count: 600)
    func fill(_ rel: String, _ dirs: Int, _ files: Int) throws {
        for i in 0..<dirs {
            let u = try t.dir("\(rel)/d\(i % 10)/s\(i)")
            for f in 0..<files { fm.createFile(atPath: u.path + "/f\(f).js", contents: d) }
        }
    }
    for p in 0..<40 {
        try t.file("dev/g\(p % 4)/p\(p)/package.json"); try t.file("dev/g\(p % 4)/p\(p)/package-lock.json")
        try t.file("dev/g\(p % 4)/p\(p)/node_modules/.package-lock.json"); try t.file("dev/g\(p % 4)/p\(p)/.git/HEAD")
        try fill("dev/g\(p % 4)/p\(p)/node_modules", 40, 15); try fill("dev/g\(p % 4)/p\(p)/src", 40, 10)
    }
    for c in [".gradle/caches", ".m2/repository"] { try fill(c, 500, 20) }
    let context = RuleContext(home: t.url, scanRoots: [t.url.appendingPathComponent("dev", isDirectory: true)])
    let clock = ContinuousClock()
    var rule: [Double] = [], all: [Double] = []
    func ms(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000 }
    var n = 0, m = 0
    for _ in 0..<12 {
        rule.append(ms(clock.measure { n = DevArtifactRule().scan(context).count }))
        all.append(ms(await clock.measure { m = await RuleEngine.standard().scan(context, gate: SafetyGate(home: t.url)).count }))
    }
    print("BENCH proje kuralı ms:", rule.sorted().map { Int($0) }, "bulgu", n)
    print("BENCH bütün kurallar ms:", all.sorted().map { Int($0) }, "bulgu", m)
}
