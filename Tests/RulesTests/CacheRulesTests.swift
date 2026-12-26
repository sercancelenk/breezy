import Foundation
import Testing
import TestSupport
import CleanerCore
import Safety
@testable import Rules

private func scan(_ t: TempDir, _ c: FindingCategory) async -> [String: Finding] {
    let out = await RuleEngine.standard().scan(RuleContext(home: t.url), gate: SafetyGate(home: t.url), categories: [c])
    return Dictionary(uniqueKeysWithValues: out.map { (String($0.url.path.components(separatedBy: t.url.lastPathComponent + "/").last ?? ""), $0) })
}

/// Ortak önbellek yalnızca aracın kendisi geri getiriyorsa ve 30 gündür kullanılmamışsa önerilir.
@Test func sharedDeveloperCachesAreRecommendedOnlyWhenQuiet() async throws {
    let t = try TempDir(); defer { t.remove() }
    let all = [".gradle/caches", ".gradle/wrapper/dists", ".cargo/registry", ".cargo/git", ".npm/_cacache", ".npm/_npx", ".m2/repository",
               "Library/pnpm/store", "go/pkg/mod"]
    for d in all { try t.file(d + "/a/x.bin", bytes: 9_000) }
    for secret in [".gradle/gradle.properties", ".m2/settings.xml", ".cargo/credentials.toml"] { try t.file(secret, bytes: 9_000) }
    for d in [".gradle", ".cargo", ".npm", ".m2", "Library", "go"] { try t.age(d, daysAgo: 40) }
    var out = await scan(t, .devCache)
    #expect(Set(out.keys) == Set(all))
    #expect(Set(out.filter { $0.value.verdict == .recommended }.keys) == [".gradle/caches", ".gradle/wrapper/dists", ".cargo/registry", ".cargo/git", ".npm/_cacache"])

    // Wrapper klasörüne derlemede yazılmaz; Gradle'ın kullanıldığını öbür klasör söyler.
    try t.setModified(".gradle/caches/a/x.bin", daysAgo: 2)
    try t.file(".cargo/.global-cache")
    out = await scan(t, .devCache)
    #expect(Set(out.filter { $0.value.verdict == .recommended }.keys) == [".npm/_cacache"])
    #expect(out[".gradle/wrapper/dists"]?.verdict.reason?.contains("2 gün önce") == true)
}

@Test func homeCacheFolderIsListedPerToolAndNeverRecommended() async throws {
    let t = try TempDir(); defer { t.remove() }
    for d in ["huggingface", "uv", "pre-commit", "bilinmeyen"] { try t.file(".cache/\(d)/x.bin", bytes: 1_100_000) }
    try t.file(".cache/ufak/x.bin")
    try t.age(".cache", daysAgo: 400)
    let out = await scan(t, .devCache)
    #expect(Set(out.keys) == [".cache/huggingface", ".cache/uv", ".cache/pre-commit", ".cache/bilinmeyen"])
    #expect(out.values.allSatisfy { $0.verdict != .recommended })
    #expect(out[".cache/uv"]?.impact.note.contains("uv cache clean") == true)
}
