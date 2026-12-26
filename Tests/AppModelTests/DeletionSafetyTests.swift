import Foundation
import Testing
import TestSupport
import CleanerCore
import DiskScanner
import Rules
import Preferences
import Cleaning
@testable import AppModel

@MainActor private func model(_ t: TempDir, trasher: any Trasher = StubTrasher(), excluded: [String] = [],
                              roots: [String] = ["w"], added: @escaping @Sendable (URL) -> Date? = DirectorySizer.dateAdded) -> ScanViewModel {
    let m = ScanViewModel(store: SettingsStore(fileURL: t.url.appendingPathComponent("s.json")),
                          secrets: InMemorySecretStore(), home: t.url, trasher: trasher, http: StubHTTP(json: "{}"), dateAdded: added)
    m.settings.scanRoots = roots.map { t.url.appendingPathComponent($0).path }
    m.settings.excludedPaths = excluded.map { t.url.appendingPathComponent($0).path }
    return m
}

@MainActor private func selectedNames(_ m: ScanViewModel) -> Set<String> {
    Set(m.selectedFindings().map { $0.url.lastPathComponent })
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

/// Klasörün kendi tarihi gerçek kullanımı göstermez; yalnızca bütünüyle hareketsiz projenin çıktısı seçili gelir.
@MainActor @Test func onlyOutputsOfQuietProjectsArePreselected() async throws {
    let t = try TempDir(); defer { t.remove() }
    for p in ["eski", "aktif"] {
        for f in ["package.json", "package-lock.json", "node_modules/.package-lock.json", "node_modules/a/i.js"] { try t.file("w/\(p)/\(f)", bytes: 9_000) }
        try t.age("w/\(p)", daysAgo: 200)
    }
    try t.setModified("w/aktif/package.json", daysAgo: 1)
    let trash = StubTrasher(), m = model(t, trasher: trash, added: { _ in nil })
    await m.scan()
    #expect(m.findings.count == 2)
    #expect(m.selected == [t.url.path + "/w/eski/node_modules"])
    // Tarama ile silme arasında projeye dönülürse öneri geçersizdir.
    try t.file("w/eski/src/derin/yeni.js")
    await m.clean(m.chosen())
    #expect(await trash.trashed.isEmpty)
    #expect(m.report?.failures.first?.message.contains("Taramadan sonra kullanılmış") == true)
}

@MainActor @Test func parentOfAnExcludedFolderIsNeverTrashed() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Caches/CocoaPods/keep/x.bin", bytes: 10_000)
    let trash = StubTrasher()
    let m = model(t, trasher: trash, excluded: ["Library/Caches/CocoaPods/keep"])
    await m.scan()
    m.selected = Set(m.findings.map(\.id))
    await m.clean(m.chosen())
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
    await m.clean(m.chosen())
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

/// Korunan öğe listede görünür, nedeni yazar ama seçilemez ve toplama girmez.
@MainActor @Test func blockedParentIsShownWithItsReasonButCannotBeSelected() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Caches/CocoaPods/keep/x.bin", bytes: 10_000)
    let m = model(t, excluded: ["Library/Caches/CocoaPods/keep"])
    await m.scan()
    let f = try #require(m.findings.first)
    #expect(f.isBlocked && f.verdict.reason?.contains("keep") == true)
    m.toggle(f)
    #expect(m.selected.isEmpty && m.totalBytes == 0)
    let row = m.summary(.category(.cache))
    #expect(row.count == 0 && row.bytes == 0 && row.state == .found)      // korunan öğe var: "Temiz" denmez, sayılmaz da
}

/// AI güveni yükseltse bile kişisel olabilecek bir .dmg toplu seçime giremez.
@MainActor @Test func aiCannotBringAnItemIntoTheRecommendedSelection() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Downloads/kasa.dmg", bytes: 10_000); try t.setModified("Downloads/kasa.dmg", daysAgo: 60)
    let reply = #"{"content":[{"text":"[{\"i\":0,\"confidence\":\"high\",\"reason\":\"güvenli\"}]"}]}"#
    let m = ScanViewModel(store: SettingsStore(fileURL: t.url.appendingPathComponent("s.json")),
                          secrets: InMemorySecretStore(), home: t.url, trasher: StubTrasher(), http: StubHTTP(json: reply),
                          dateAdded: { _ in Date().addingTimeInterval(-60 * 86_400) })
    await m.scan()
    let profile = ProviderProfile.anthropic()
    m.settings.profiles = [profile]; m.settings.activeProfileID = profile.id; m.settings.aiEnabled = true
    await m.runAI(try #require(m.aiPrompt()))
    #expect(m.findings.first?.confidence == .high)
    m.selectRecommended()
    #expect(m.selected.isEmpty)
}

/// Hariç listesi okunamadıysa kullanıcı onaylayana kadar hiçbir şey önerilmez.
@MainActor @Test func nothingIsRecommendedWhileTheExclusionListIsUnknown() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Caches/CocoaPods/x.bin", bytes: 10_000)
    try Data(#"{"excludedPaths":["/ke"#.utf8).write(to: t.url.appendingPathComponent("s.json"))
    let m = ScanViewModel(store: SettingsStore(fileURL: t.url.appendingPathComponent("s.json")),
                          secrets: InMemorySecretStore(), home: t.url, trasher: StubTrasher(), http: StubHTTP(json: "{}"))
    #expect(m.settingsNotice?.contains("bozuk") == true)
    await m.scan()
    #expect(m.findings.count == 1 && m.selected.isEmpty)
    m.acknowledgeSettingsNotice()
    m.selectRecommended()
    #expect(m.settingsNotice == nil && m.selected.count == 1)
}

@MainActor @Test func exclusionInsideAnAlreadySelectedItemIsRespected() async throws {
    let t = try TempDir(); defer { t.remove() }
    let keep = try t.file("Library/Caches/CocoaPods/keep/x.bin", bytes: 10_000).deletingLastPathComponent()
    let trash = StubTrasher()
    let m = model(t, trasher: trash)
    await m.scan()
    #expect(m.selected.count == 1)
    m.settings.excludedPaths = [keep.path]
    await m.clean(m.chosen())
    #expect(await trash.trashed.isEmpty && m.report?.failures.count == 1)
}
