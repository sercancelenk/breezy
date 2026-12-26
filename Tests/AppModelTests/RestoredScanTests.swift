import Foundation
import Testing
import TestSupport
import CleanerCore
import DiskMonitor
import DiskScanner
import Preferences
import Rules
import Cleaning
@testable import AppModel

@MainActor private func model(_ t: TempDir, engine: RuleEngine = .standard()) throws -> ScanViewModel {
    // Ayarlar ev klasörünün dışında durur; ölçümler Breezy'nin kendi dosyalarından etkilenmez.
    ScanViewModel(store: SettingsStore(fileURL: URL(fileURLWithPath: t.url.path + "-ayar/s.json")), secrets: InMemorySecretStore(), engine: engine,
                  scanner: HomeScanner(floor: 1_000), home: t.url, trasher: StubTrasher(), http: StubHTTP(json: "{}"), openApps: { [] },
                  readDisk: { DiskUsage(total: 10_000_000, free: 1_000_000) })
}

private func sample() throws -> TempDir {
    let t = try TempDir()
    try t.file("Library/Logs/a.log", bytes: 40_000)
    try t.file("Library/Caches/com.apple.dt.Xcode/a", bytes: 80_000)
    try t.file("Documents/film.mov", bytes: 400_000)
    return t
}

private func cleanUp(_ t: TempDir) {
    t.remove()
    try? FileManager.default.removeItem(atPath: t.url.path + "-ayar")
}

/// Kayıtlı özet yalnızca gösterilir: listesi, seçimi, önerisi ve taşınacak öğesi yoktur.
@MainActor @Test func relaunchShowsTheLastNumbersButOffersNothingToClean() async throws {
    let t = try sample(); defer { cleanUp(t) }
    let m = try model(t)
    await m.scan(); await m.files.scan()
    let before = m.summary(.overview)
    #expect(!before.isSaved && before.bytes > 0 && !m.recommendedFindings.isEmpty)

    let later = try model(t)
    await later.refreshDisk()
    let after = later.summary(.overview)
    #expect(after.isSaved && after.bytes == before.bytes && after.count == before.count && after.scannedAt == before.scannedAt)
    #expect(later.summary(.folder(.documents)).bytes == m.summary(.folder(.documents)).bytes)
    #expect(later.topFolders.folders == m.topFolders.folders && later.topFolders.measuredAt != nil)
    #expect(later.findings.isEmpty && later.selected.isEmpty && later.recommendedFindings.isEmpty && later.undecided.isEmpty)
    later.selectRecommended()
    #expect(later.chosen().isEmpty && later.selection(in: .smart).count == 0 && later.recommendedBytes == 0)
    await later.clean(later.chosen())
    #expect(FileManager.default.fileExists(atPath: t.url.path + "/Library/Logs/a.log"))
    #expect(later.diskParts.map(\.kind).contains(.cleanable) && later.diskParts.reduce(0) { $0 + $1.bytes } == 10_000_000)
}

/// Tek kategori taranınca diğerleri kendi eski tarihleriyle kalır; toplam satırların toplamıdır.
@MainActor @Test func scanningOneGroupKeepsTheOtherSavedRows() async throws {
    let t = try sample(); defer { cleanUp(t) }
    let m = try model(t)
    await m.scan()
    let later = try model(t)
    try FileManager.default.removeItem(atPath: t.url.path + "/Library/Logs/a.log")
    await later.scan([.logs, .homebrew])
    #expect(!later.summary(.category(.logs)).isSaved && later.summary(.category(.logs)).state == .clean)
    #expect(later.summary(.category(.cache)).isSaved && later.summary(.category(.cache)).bytes == m.summary(.category(.cache)).bytes)
    #expect(later.summary(.overview).isSaved && later.summary(.overview).bytes == m.summary(.category(.cache)).bytes)
    let third = try model(t)
    #expect(third.summary(.category(.logs)).state == .clean && third.summary(.category(.cache)).bytes > 0)
    #expect(third.summary(.category(.cache)).scannedAt == m.summary(.category(.cache)).scannedAt)
}

/// Hiç taranmamış satır varken toplam yazılmaz.
@MainActor @Test func totalWaitsForEveryRow() async throws {
    let t = try sample(); defer { cleanUp(t) }
    let m = try model(t)
    await m.scan([.logs])
    #expect(m.summary(.category(.logs)).state == .found && m.summary(.overview).state == .notScanned)
    #expect(m.summary(of: [.logs]).bytes == m.summary(.category(.logs)).bytes && m.summary(of: [.logs, .cache]).state == .notScanned)
}

@MainActor @Test func cleanedItemsDoNotComeBackAfterRelaunch() async throws {
    let t = try sample(); defer { cleanUp(t) }
    let m = try model(t)
    await m.scan(); await m.files.scan()
    let home = try #require(m.topFolders.folders.first { $0.name == "Library" }).bytes
    let moved = m.chosen()
    await m.clean(moved)
    let later = try model(t)
    #expect(later.summary(.overview).bytes == m.summary(.overview).bytes)
    #expect(try #require(later.topFolders.folders.first { $0.name == "Library" }).bytes == home - moved.reduce(0) { $0 + $1.size })
}

/// Kayıtlı ev ölçümü varken yapılan temizlik kayıttan da düşer.
@MainActor @Test func cleaningAlsoShrinksTheSavedHome() async throws {
    let t = try sample(); defer { cleanUp(t) }
    let m = try model(t)
    await m.scan(); await m.files.scan()
    let later = try model(t)
    await later.scan()
    let before = try #require(later.topFolders.folders.first { $0.name == "Library" }).bytes, moved = later.chosen()
    await later.clean(moved)
    #expect(try #require(later.topFolders.folders.first { $0.name == "Library" }).bytes == before - moved.reduce(0) { $0 + $1.size })
    #expect(later.summary(.large).state == .notScanned)          // hangi büyük öğenin gittiği bilinmiyor
}

@MainActor @Test func damagedRecordMeansNotScanned() async throws {
    let t = try sample(); defer { cleanUp(t) }
    let m = try model(t)
    await m.scan()
    try Data("çöp".utf8).write(to: URL(fileURLWithPath: t.url.path + "-ayar/last-scan.json"))
    #expect(try model(t).summary(.overview).state == .notScanned)
}

@MainActor @Test func safeAndUndecidedPartsAddUpToTheCleanableTotal() async throws {
    let t = try sample(); defer { cleanUp(t) }
    try t.file("Library/Caches/com.bilinmeyen.uygulama/a", bytes: 60_000)
    let m = try model(t)
    await m.refreshDisk(); await m.scan(); await m.files.scan()
    #expect(m.recommendedBytes + m.undecided.reduce(0) { $0 + $1.bytes } == m.summary(.overview).bytes)
    #expect(m.undecided.map(\.category) == [.cache])
    let parts = Dictionary(uniqueKeysWithValues: m.diskParts.map { ($0.kind, $0.bytes) })
    #expect(parts[.safe] == m.recommendedBytes && parts[.decide] == m.undecided[0].bytes && parts.values.reduce(0, +) == 10_000_000)
}

/// Kayıtlı satırlarla yeni taranan satır yan yanayken öneri ve temizlik yalnızca yeni taranandan gelir.
@MainActor @Test func mixedSavedAndFreshRowsCleanOnlyTheFreshOnes() async throws {
    let t = try sample(); defer { cleanUp(t) }
    let m = try model(t)
    await m.scan()
    #expect(Set(m.recommendedFindings.map(\.category)) == [.logs, .cache])
    let later = try model(t)
    #expect(later.safeChoice().isEmpty)
    await later.refreshDisk(); await later.scan([.logs])
    #expect(later.summary(.overview).isSaved && !later.recommendedFindings.isEmpty)
    #expect(later.recommendedFindings.allSatisfy { $0.category == .logs } && later.safeChoice().allSatisfy { $0.category == .logs })
    #expect(later.selected == Set(later.recommendedFindings.map(\.id)) && !later.diskParts.contains { $0.kind == .safe })
    await later.clean(later.safeChoice())
    let moved = try #require(later.report).trashed
    #expect(!moved.isEmpty && moved.allSatisfy { !$0.url.path.contains("/Library/Caches/") })
    #expect(later.summary(.category(.cache)).bytes == m.summary(.category(.cache)).bytes)
}

/// Ana sayfadaki düğme yalnızca önerilenleri onaya götürür; vazgeçilince kullanıcının seçimi durduğu gibi kalır.
@MainActor @Test func safeChoiceLeavesTheUsersSelectionAlone() async throws {
    let t = try sample(); defer { cleanUp(t) }
    try t.file("Library/Caches/com.bilinmeyen.uygulama/a", bytes: 60_000)
    let m = try model(t)
    await m.scan()
    let kept = try #require(m.recommendedFindings.first), extra = try #require(m.cleanableFindings.first { $0.verdict != .recommended })
    m.toggle(kept); m.toggle(extra)
    let mine = m.selected
    #expect(Set(m.safeChoice().map(\.id)) == Set(m.recommendedFindings.map(\.id)) && !m.safeChoice().contains { $0.id == extra.id })
    #expect(m.selected == mine && mine.contains(extra.id) && !mine.contains(kept.id))
}

/// Bir kategori yeniden taranırken temizlik başlamaz.
@MainActor @Test func nothingIsCleanedWhileACategoryIsBeingScanned() async throws {
    let t = try sample(); defer { cleanUp(t) }
    let m = try model(t)
    await m.scan()
    let items = m.safeChoice()
    m.startScan(of: [.cache])
    #expect(!m.canClean && m.safeChoice().isEmpty)
    await m.clean(items)
    #expect(m.report == nil)
    while !m.scanningCategories.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
    #expect(m.canClean && !m.safeChoice().isEmpty)
}
