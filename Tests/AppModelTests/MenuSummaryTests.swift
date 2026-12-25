import Foundation
import Testing
import TestSupport
import CleanerCore
import DiskMonitor
import Rules
import Preferences
@testable import AppModel

@MainActor private func model(_ t: TempDir, engine: RuleEngine = .standard(),
                              readDisk: @escaping @Sendable () throws -> DiskUsage = { DiskUsage(total: 100, free: 40) }) -> ScanViewModel {
    ScanViewModel(store: SettingsStore(fileURL: t.url.appendingPathComponent("s.json")), secrets: InMemorySecretStore(),
                  engine: engine, home: t.url, trasher: StubTrasher(), http: StubHTTP(json: "{}"), readDisk: readDisk)
}

@MainActor @Test func menuTellsNotScannedCleanAndFoundApart() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Logs/a.log", bytes: 10_000)
    let m = model(t)
    #expect(m.summary(.category(.logs)).state == .notScanned)
    await m.scan()
    #expect(m.summary(.category(.logs)).state == .found && m.summary(.category(.logs)).count == 1)
    #expect(m.summary(.category(.xcode)).state == .clean)
    #expect(m.summary(.large).state == .notScanned)      // ayrı tarama
    let later = Date().addingTimeInterval(25 * 3600)
    #expect(m.summary(.category(.logs), now: later).state == .stale)
}

/// Okunamayan klasör varsa sayı "en az" olur, "temiz" görünmez.
@MainActor @Test func unreadableFolderMakesTheRowPartial() async throws {
    let t = try TempDir(); defer { t.remove() }
    let locked = try t.dir("Library/Logs")
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
    let m = model(t)
    await m.scan()
    #expect(m.summary(.category(.logs)).state == .partial)
    #expect(m.summary(.category(.xcode)).state == .clean)
}

private struct SlowRule: Rule {
    let category: FindingCategory
    var categories: Set<FindingCategory> { [category] }
    func scan(_ context: RuleContext) -> [Finding] {
        while !Task.isCancelled { usleep(1_000) }
        return []
    }
}

@MainActor @Test func scanningIsVisibleAndCancellingKeepsTheOldState() async throws {
    let t = try TempDir(); defer { t.remove() }
    let m = model(t, engine: RuleEngine(rules: [SlowRule(category: .logs)]))
    m.startScan()
    #expect(m.summary(.category(.logs)).state == .scanning)
    await m.clean([])                                 // tarama sürerken temizlik başlamaz
    #expect(m.phase == .scanning && !m.canClean)
    m.cancelScan()
    await m.scanTask?.value
    #expect(m.summary(.category(.logs)).state == .notScanned)
}

/// Temizlenebilir toplam yalnızca gereksiz olabilecekleri sayar ve satırların toplamına eşittir.
@MainActor @Test func cleanableTotalExcludesPersonalFilesAndMatchesTheRows() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Logs/a.log", bytes: 10_000)
    try t.file("Library/Caches/com.x/a", bytes: 20_000)
    try t.file("Downloads/eski.pdf", bytes: 50_000); try t.setModified("Downloads/eski.pdf", daysAgo: 200)
    try t.file("Library/Application Support/MobileSync/Backup/abc/x", bytes: 30_000)
    let m = model(t)
    await m.scan()
    let rows = FindingCategory.allCases.filter(\.isCleanable).map { m.summary(.category($0)).bytes }.reduce(0, +)
    #expect(m.summary(.overview).bytes == rows)
    #expect(m.summary(.category(.backup)).bytes > 0 && rows < m.totalBytes)
}

@MainActor @Test func trashedItemsLeaveTheRowAtOnce() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Logs/a.log", bytes: 10_000)
    let m = model(t)
    await m.scan()
    await m.clean(m.chosen())
    #expect(m.summary(.category(.logs)).state == .clean)
}

@MainActor @Test func unknownDiskStateIsNotShownAsFull() async throws {
    let t = try TempDir(); defer { t.remove() }
    let m = model(t, readDisk: { throw DiskMonitor.Unavailable() })
    await m.refreshDisk()
    #expect(m.disk == nil)
}

@MainActor @Test func selectionCountAndBytesDescribeTheSameItems() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Logs/a.log", bytes: 10_000)
    try t.file("Library/Developer/Xcode/DerivedData/o", bytes: 20_000)
    let m = model(t)
    await m.scan()
    let logs = m.findings.filter { $0.category == .logs }
    let chosen = m.selection(in: .category(.logs))
    #expect(chosen.count == 1 && chosen.bytes == logs[0].size && m.selected.count == 2)
}

@MainActor @Test func thresholdUsesTheSameUnitsAsTheScreen() throws {
    let t = try TempDir(); defer { t.remove() }
    let m = model(t)
    #expect(m.largeThresholdBytes == 1_000_000_000)          // varsayılan 1024 = "1 GB"
    m.settings.largeItemThresholdMB = 500
    #expect(m.largeThresholdBytes == 500_000_000)
}

/// Kategori sayfasında yapılan seçim ve temizlik diğer kategorilere dokunmaz.
@MainActor @Test func aCategoryPageOnlyTouchesItsOwnItems() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Logs/a.log", bytes: 10_000)
    try t.file("Library/Developer/Xcode/DerivedData/o", bytes: 20_000)
    let m = model(t)
    await m.scan()
    m.clearSelection(in: .category(.logs))
    #expect(m.selection(in: .category(.logs)).count == 0 && m.selection(in: .category(.xcode)).count == 1)
    m.selectRecommended(in: .category(.logs))
    await m.clean(m.chosen(in: .category(.logs)))
    #expect(m.findings.map(\.category) == [.xcode] && m.selection(in: .smart).count == 1)
}
