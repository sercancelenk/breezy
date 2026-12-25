import Foundation
import Testing
import TestSupport
import CleanerCore
import Rules
import Preferences
import Cleaning
@testable import AppModel

@MainActor private func model(_ t: TempDir, trasher: any Trasher = StubTrasher(), excluded: [String] = [],
                              roots: [String] = ["w"]) -> ScanViewModel {
    let m = ScanViewModel(store: SettingsStore(fileURL: t.url.appendingPathComponent("s.json")),
                          secrets: InMemorySecretStore(), home: t.url, trasher: trasher, http: StubHTTP(json: "{}"))
    m.settings.scanRoots = roots.map { t.url.appendingPathComponent($0).path }
    m.settings.excludedPaths = excluded.map { t.url.appendingPathComponent($0).path }
    return m
}

@MainActor private func selectedNames(_ m: ScanViewModel) -> Set<String> {
    Set(m.selectedFindings.map { $0.url.lastPathComponent })
}

/// Geri gelmeyen veri tutan ya da tanınmayan hiçbir önbellek önceden seçilmez.
@MainActor @Test func riskyOrUnknownCachesAreNeverPreselected() async throws {
    let t = try TempDir(); defer { t.remove() }
    for rel in ["JetBrains/IntelliJIdea2026.2/LocalHistory/changes.storageData", "Google/AndroidStudio2026.1/x.bin",
                "pypoetry/virtualenvs/app-py3.13/pyvenv.cfg", "com.spotify.client/Data/1.bin",
                "ms-playwright/chromium/x.bin", "com.bilinmeyen.uygulama/x.bin"] {
        try t.file("Library/Caches/" + rel, bytes: 10_000)
    }
    try t.file("Library/Caches/CocoaPods/x.bin", bytes: 10_000)
    let m = model(t)
    await m.scan()
    #expect(m.findings.count == 7)
    #expect(selectedNames(m) == ["CocoaPods"])
}

/// Klasörün kendi tarihi gerçek kullanımı göstermez; yaşı kanıtlanamayan çıktı seçili gelmez.
@MainActor @Test func projectOutputsAreNotPreselectedWhileTheirAgeIsUnproven() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("w/p/package.json"); try t.file("w/p/node_modules/a/i.js", bytes: 9_000)
    try t.setModified("w/p/node_modules", daysAgo: 90)
    let m = model(t)
    await m.scan()
    #expect(m.findings.map { $0.url.lastPathComponent } == ["node_modules"])
    #expect(m.selected.isEmpty)
}

@MainActor @Test func parentOfAnExcludedFolderIsNeverTrashed() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Caches/CocoaPods/keep/x.bin", bytes: 10_000)
    let trash = StubTrasher()
    let m = model(t, trasher: trash, excluded: ["Library/Caches/CocoaPods/keep"])
    await m.scan()
    m.selected = Set(m.findings.map(\.id))
    await m.clean()
    #expect(await trash.trashed.isEmpty)
}

@MainActor @Test func exclusionAddedAfterTheScanIsRespected() async throws {
    let t = try TempDir(); defer { t.remove() }
    let dir = try t.file("Library/Caches/CocoaPods/x.bin", bytes: 10_000).deletingLastPathComponent()
    let trash = StubTrasher()
    let m = model(t, trasher: trash)
    await m.scan()
    m.selected = Set(m.findings.map(\.id))
    m.settings.excludedPaths = [dir.path]
    await m.clean()
    #expect(await trash.trashed.isEmpty)
}

/// Mac diski harf büyüklüğünü ayırmaz: `Projects` ve `projects` aynı klasördür.
@MainActor @Test func letterCaseNeitherDuplicatesFindingsNorDefeatsExclusions() async throws {
    let t = try TempDir(); defer { t.remove() }
    for p in ["a", "b"] {
        try t.file("Projects/\(p)/package.json"); try t.file("Projects/\(p)/node_modules/i.js", bytes: 9_000)
    }
    let m = model(t, excluded: ["projects/b"], roots: ["Projects", "projects"])
    await m.scan()
    #expect(m.findings.map { $0.url.pathComponents.suffix(2).joined(separator: "/") } == ["a/node_modules"])
}
