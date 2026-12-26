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

@Test func unreadablePartsNeverReadAsRecentUse() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file(".npm/_cacache/a/x.bin", bytes: 9_000); try t.dir(".npm/_cacache/kilitli"); try t.age(".npm", daysAgo: 200)
    let locked = t.url.appendingPathComponent(".npm/_cacache/kilitli").path
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
    #expect(await scan(t, .devCache)[".npm/_cacache"]?.verdict == .manual("Bazı yerleri okuyamadık; en son ne zaman kullanıldığını bilmiyoruz."))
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

/// Slack, VS Code ve Cursor'ın yalnızca önbellekleri bulunur; sohbet, ayar ve kaydedilmemiş dosyalar asla.
@Test func appCachesAreFoundWithoutTouchingAppData() async throws {
    let t = try TempDir(); defer { t.remove() }
    let mb = 1_100_000
    let caches = ["Slack/Cache", "Code/CachedData", "Code/Code Cache", "Cursor/CachedExtensionVSIXs"].map { "Library/Application Support/" + $0 }
    let data = ["Slack/Local Storage", "Slack/Service Worker", "Code/User", "Code/Backups", "Cursor/User", "Signal/Cache"].map { "Library/Application Support/" + $0 }
    for d in caches + data { try t.file(d + "/x.bin", bytes: mb) }
    let box = "Library/Containers/"
    for d in ["com.ornek.app/Data/Library/Caches/com.ornek.app", "com.tinyspeck.slackmacgap/Data/Library/Caches/com.tinyspeck.slackmacgap",
              "com.apple.Notes/Data/Library/Caches/com.apple.Notes", "com.ornek.app/Data/Documents/x"] { try t.file(box + d + "/x.bin", bytes: 10 * mb) }
    let out = await scan(t, .cache)
    let ornek = box + "com.ornek.app/Data/Library/Caches/com.ornek.app", slack = box + "com.tinyspeck.slackmacgap/Data/Library/Caches/com.tinyspeck.slackmacgap"
    #expect(Set(out.keys) == Set(caches + [ornek, slack]))
    #expect(Set(out.filter { $0.value.verdict == .recommended }.keys) == Set(caches + [slack]))
    #expect(out.values.allSatisfy { !$0.isBlocked })
}

@Test func oldJetBrainsVersionsAreListedSeparatelyButNeverRecommended() async throws {
    let t = try TempDir(); defer { t.remove() }
    for d in ["IntelliJIdea2024.1", "IntelliJIdea2026.10", "IntelliJIdea2026.2", "PyCharm2025.3", "Toolbox"] {
        try t.file("Library/Caches/JetBrains/\(d)/x.bin", bytes: 9_000)
    }
    let out = await scan(t, .cache)
    func reason(_ n: String) -> String { out["Library/Caches/JetBrains/" + n]?.reason ?? "yok" }
    #expect(out.count == 5 && out.values.allSatisfy { $0.verdict == .manual("Silinirse geri gelmez.") })
    #expect(reason("IntelliJIdea2024.1").contains("IntelliJIdea 2026.10 de var") && reason("IntelliJIdea2026.2").contains("Eski sürümden"))
    #expect(!reason("IntelliJIdea2026.10").contains("Eski") && !reason("PyCharm2025.3").contains("Eski") && !reason("Toolbox").contains("Eski"))
}
