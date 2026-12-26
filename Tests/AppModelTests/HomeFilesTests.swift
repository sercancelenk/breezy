import Foundation
import Testing
import TestSupport
import CleanerCore
import DiskScanner
import Rules
import Preferences
import AI
import Cleaning
@testable import AppModel

@MainActor private func model(_ t: TempDir, trasher: any Trasher = StubTrasher(), scanner: any TreeScanning = HomeScanner(floor: 50_000),
                              engine: RuleEngine = .standard(), http: any HTTPClient = StubHTTP(json: "{}"),
                              synced: @escaping @Sendable (URL) -> Bool = { _ in false },
                              added: @escaping @Sendable (URL) -> Date? = { _ in nil }) -> ScanViewModel {
    let m = ScanViewModel(store: SettingsStore(fileURL: t.url.appendingPathComponent("s.json")), secrets: InMemorySecretStore(),
                          engine: engine, scanner: scanner, home: t.url, trasher: trasher, http: http, isSynced: synced, dateAdded: added)
    m.settings.scanRoots = []
    return m
}

@MainActor private func node(_ m: ScanViewModel, _ t: TempDir, _ rel: String) throws -> FolderNode {
    try #require(m.files.tree?.node(at: t.url.path + "/" + rel), "\(rel)")
}

private func film(_ t: TempDir) throws {
    try t.file("Documents/film/a.mov", bytes: 200_000)
    try t.file("Documents/film/b.mov", bytes: 120_000)
}

@Test func selectingAFolderAbsorbsWhatIsInside() {
    var s = PathSelection()
    s.toggle("/h/film/a.mov"); s.toggle("/h/film2")
    #expect(s.state("/h/film") == .mixed)
    s.toggle("/h/film")
    #expect(s.paths == ["/h/film", "/h/film2"] && s.state("/h/film/a.mov") == .included)
    s.toggle("/h/film/a.mov")                       // dahil olan ayrıca değiştirilemez
    #expect(s.paths == ["/h/film", "/h/film2"])
    s.toggle("/h/film")
    #expect(s.paths == ["/h/film2"])
}

/// Klasör bütün olarak, tek işlemle taşınır; içindekiler ayrıca sayılmaz.
@MainActor @Test func wholeFolderIsTrashedOnceWithItsFullSize() async throws {
    let t = try TempDir(); defer { t.remove() }
    try film(t)
    let trash = StubTrasher(), m = model(t, trasher: trash)
    await m.files.scan()
    #expect(m.files.selection.paths.isEmpty)
    let folder = try node(m, t, "Documents/film")
    m.files.toggle(try node(m, t, "Documents/film/a.mov"))
    m.files.toggle(folder)
    let chosen = m.selection(in: .files(.documents))
    #expect(chosen.count == 1 && chosen.bytes == folder.bytes)
    let before = m.summary(.folder(.documents)).bytes
    await m.clean(m.chosen(in: .files(.documents)))
    #expect(await trash.trashed.map(\.path) == [folder.path])
    #expect(m.summary(.folder(.documents)).bytes == before - folder.bytes && m.files.selection.paths.isEmpty)
}

@MainActor @Test func mainFoldersOpenButCannotBeSelected() async throws {
    let t = try TempDir(); defer { t.remove() }
    try film(t)
    let m = model(t)
    await m.files.scan()
    let docs = try node(m, t, "Documents")
    m.files.toggle(docs)
    #expect(m.files.selection.paths.isEmpty && m.files.blockReason(docs)?.contains("Ana klasörler") == true)
    #expect(m.files.rows(under: .documents, expanded: []).map(\.id) == [docs.path + "/film"])
}

/// Hariç yol içeren klasör seçilemez, yanındakiler seçilebilir; seçimden sonra eklenen hariç yol da korunur.
@MainActor @Test func folderHoldingAnExcludedPlaceIsLockedEvenAfterSelection() async throws {
    let t = try TempDir(); defer { t.remove() }
    try film(t)
    let trash = StubTrasher(), m = model(t, trasher: trash)
    await m.files.scan()
    let folder = try node(m, t, "Documents/film")
    m.files.toggle(folder)
    m.settings.excludedPaths = [folder.path + "/b.mov"]
    #expect(m.files.blockReason(folder)?.contains("b.mov") == true)
    #expect(m.selection(in: .files(nil)).count == 0)
    await m.clean(m.chosen(in: .files(nil)))
    #expect(await trash.trashed.isEmpty)
    m.files.clearSelection(in: nil)
    m.files.toggle(try node(m, t, "Documents/film/a.mov"))
    #expect(m.selection(in: .files(nil)).count == 1)
}

@MainActor @Test func folderWeCannotFullyReadCannotBeSelected() async throws {
    let t = try TempDir(); defer { t.remove() }
    try film(t)
    let locked = try t.dir("Documents/film/kilitli")
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
    let m = model(t)
    await m.files.scan()
    m.files.toggle(try node(m, t, "Documents/film"))
    #expect(m.files.selection.paths.isEmpty)
    #expect(m.summary(.folder(.documents)).state == .partial)
}

/// Açılan klasörün satırları klasörün boyutunu tutar.
@MainActor @Test func rowsOfAFolderAddUpToItsSize() async throws {
    let t = try TempDir(); defer { t.remove() }
    try film(t)
    for i in 0..<5 { try t.file("Documents/film/k\(i).txt", bytes: 9_000) }
    let m = model(t)
    await m.files.scan()
    let folder = try node(m, t, "Documents/film")
    let rows = m.files.rows(under: .documents, expanded: [folder.path])
    let inside = rows.filter { $0.depth == 1 }.reduce(Int64(0)) { sum, r in
        switch r.content { case .node(let n): sum + n.bytes; case .rest(_, let b): sum + b }
    }
    #expect(inside == folder.bytes && rows.last?.content != .node(folder))
}

private func folder(_ path: String, _ bytes: Int64, _ children: [FolderNode] = []) -> FolderNode {
    FolderNode(path: path, kind: .folder, bytes: bytes, children: children)
}

private struct FixedTree: TreeScanning {
    let tree: @Sendable (String) -> FolderNode
    func scan(home: URL, cancel: CancelFlag, onNode: @escaping @Sendable (FolderNode, String) -> Void) -> FolderNode? { tree(home.path) }
}

/// Büyük dosyalar: iç içe olanlar bir kez; dağınık büyüklük klasörün kendisiyle, temizlenebilir öğe hiç sayılmadan gelir.
@MainActor @Test func biggestItemsNeverOverlap() async throws {
    let t = try TempDir(); defer { t.remove() }
    let m = model(t, scanner: FixedTree { h in
        folder(h, 100_000, [
            folder(h + "/dev", 50_000, [folder(h + "/dev/a", 9_000), folder(h + "/dev/b", 2_000)]),       // kalan 41 → dev
            folder(h + "/Movies", 20_000, [folder(h + "/Movies/x", 12_000), folder(h + "/Movies/y", 7_500)]),
            folder(h + "/w", 9_000, [folder(h + "/w/node_modules", 8_500)]),
        ])
    })
    await m.files.scan()
    let found = m.files.biggest(atLeast: 5_000, covered: [t.url.path + "/w/node_modules"])
    #expect(found.map(\.name) == ["dev", "x", "y"])
    #expect(found.reduce(0) { $0 + $1.bytes } <= 100_000)
}

@MainActor @Test func untouchedListUsesTheNewestFileInside() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Downloads/eski/a.bin", bytes: 190_000); try t.setModified("Downloads/eski/a.bin", daysAgo: 200)
    try t.file("Downloads/aktif/a.bin", bytes: 90_000); try t.file("Downloads/aktif/yeni.txt")
    try t.setModified("Downloads/aktif/a.bin", daysAgo: 200); try t.setModified("Downloads/aktif", daysAgo: 200)
    let m = model(t)
    await m.files.scan()
    let names = m.files.untouched(in: .downloads).map { $0.path.dropFirst(t.url.path.count + 11) }
    #expect(names == ["eski", "aktif/a.bin"])
}

/// Dün indirilen eski tarihli arşiv "90 günden eski" değildir. Belgeler'de ise son değişiklik sorulur.
@MainActor @Test func recentDownloadsWithOldFileDatesAreNotOld() async throws {
    let t = try TempDir(); defer { t.remove() }
    for rel in ["Downloads/dün", "Downloads/çoktan", "Documents/arşiv"] {
        try t.file(rel + "/a.bin", bytes: 90_000); try t.age(rel, daysAgo: 800)
    }
    let m = model(t, added: { Date().addingTimeInterval($0.lastPathComponent == "çoktan" ? -200 * 86_400 : -86_400) })
    await m.files.scan()
    #expect(m.files.untouched(in: .downloads).map(\.url.lastPathComponent) == ["çoktan"])
    #expect(m.files.untouched(in: .documents).map(\.url.lastPathComponent) == ["arşiv"])
}

/// iCloud ile eşitlenen öğe ayrı onay olmadan taşınmaz.
@MainActor @Test func syncedItemsNeedASeparateConsent() async throws {
    let t = try TempDir(); defer { t.remove() }
    try film(t)
    try t.file("Movies/c.mov", bytes: 90_000)
    let trash = StubTrasher()
    let m = model(t, trasher: trash, synced: { $0.path.contains("/Documents/") })
    await m.files.scan()
    m.files.toggle(try node(m, t, "Documents/film")); m.files.toggle(try node(m, t, "Movies/c.mov"))
    let run = m.dryRun(m.chosen(in: .files(nil)))
    #expect(run.needsSyncConsent && run.allowed.first { $0.isSynced }?.warnings.contains { $0.contains("iCloud") } == true)
    await m.clean(m.chosen(in: .files(nil)))
    #expect(await trash.trashed.map(\.lastPathComponent) == ["c.mov"])
    #expect(m.report?.failures.first?.message.contains("ayrı onay") == true)
    await m.clean(m.chosen(in: .files(nil)), includingSynced: true)
    #expect(await trash.trashed.map(\.lastPathComponent) == ["c.mov", "film"])
}

@MainActor @Test func confirmationWarnsAboutRepositoriesAndRecentChanges() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("dev/p/.git/HEAD"); try t.file("dev/p/v.bin", bytes: 90_000)
    let m = model(t)
    await m.files.scan()
    m.files.toggle(try node(m, t, "dev/p"))
    let f = try #require(m.dryRun(m.chosen(in: .files(nil))).allowed.first)
    #expect(f.warnings.contains { $0.contains("git") } && f.warnings.contains { $0.contains("7 gün") })
    #expect(f.verdict != .recommended && f.impact.userData)
}

/// Bir sayfada taşınan öğe diğer sayfaların sayısından da düşer.
@MainActor @Test func trashingInOnePageUpdatesTheOthers() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Caches/CocoaPods/ic/x.bin", bytes: 200_000)
    try t.file("Library/Logs/a.log", bytes: 90_000)
    let m = model(t)
    await m.scan(); await m.files.scan()
    m.clearSelection(in: .smart)
    m.files.toggle(try node(m, t, "Library/Caches/CocoaPods/ic"))
    await m.clean(m.chosen(in: .files(nil)))
    #expect(m.findings.first { $0.category == .cache }?.size == 0)
    let before = try #require(m.files.tree).bytes
    m.selectRecommended(in: .category(.logs))
    await m.clean(m.chosen(in: .category(.logs)))
    #expect(try #require(m.files.tree).bytes <= before - 90_000)
}

private final class Latch: @unchecked Sendable {
    private let lock = NSLock()
    private var open = false
    func release() { lock.withLock { open = true } }
    func wait() { while !lock.withLock({ open }) { usleep(1_000) } }
}

private struct SlowTree: TreeScanning {
    let latch: Latch
    func scan(home: URL, cancel: CancelFlag, onNode: @escaping @Sendable (FolderNode, String) -> Void) -> FolderNode? {
        let h = home.path
        var a = folder(h + "/Documents/a", 3_000)
        a.inode = FileIdentity(of: a.url)?.inode ?? 0
        let docs = folder(h + "/Documents", 5_000, [a])
        onNode(a, docs.path); onNode(docs, h)
        onNode(folder(h + "/Movies/m", 1_000), h + "/Movies")
        latch.wait()
        return cancel.isSet ? nil : folder(h, 9_000, [docs, folder(h + "/Movies", 4_000, [folder(h + "/Movies/m", 1_000)])])
    }
}

/// İlk taramada biten klasör hemen kesinleşir; bitmeyen klasör seçilemez.
@MainActor @Test func finishedFoldersAppearWhileTheRestIsStillMeasured() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.dir("Documents/a")
    let latch = Latch(), m = model(t, scanner: SlowTree(latch: latch))
    m.files.start()
    while m.files.tree?.children.count != 2 { await Task.yield() }
    #expect(m.summary(.folder(.documents)).state == .found && m.summary(.folder(.documents)).bytes == 5_000)
    #expect(m.summary(.large).state == .scanning)
    let movies = try node(m, t, "Movies")
    #expect(m.files.blockReason(movies)?.contains("ölçülüyor") == true)
    m.files.toggle(try node(m, t, "Documents/a"))
    await m.clean(m.chosen(in: .files(nil)))                 // tarama sürerken taşınan öğe geri gelmez
    latch.release()
    await m.files.task?.value
    #expect(m.files.tree?.node(at: t.url.path + "/Documents/a") == nil && m.files.tree?.bytes == 6_000)
    #expect(m.files.selection.paths.isEmpty)
}

@MainActor @Test func cancellingTheFirstScanLeavesNothingHalfMeasured() async throws {
    let t = try TempDir(); defer { t.remove() }
    let latch = Latch(), m = model(t, scanner: SlowTree(latch: latch))
    m.files.start()
    while m.files.tree?.children.isEmpty != false { await Task.yield() }
    m.files.cancel(); latch.release()
    await m.files.task?.value
    #expect(m.files.tree == nil && !m.files.isScanning && m.summary(.large).state == .notScanned)
}

/// Üst klasör henüz bitmeden taşınan öğe, klasör bitince de geri gelmez.
@MainActor @Test func itemTrashedBeforeItsParentFinishesStaysGone() async throws {
    struct Tree: TreeScanning {
        let first: Latch, last: Latch
        func scan(home: URL, cancel: CancelFlag, onNode: @escaping @Sendable (FolderNode, String) -> Void) -> FolderNode? {
            let h = home.path
            var iso = FolderNode(path: h + "/Downloads/big.iso", kind: .file, bytes: 4_000)
            iso.inode = FileIdentity(of: iso.url)?.inode ?? 0
            let downloads = folder(h + "/Downloads", 5_000, [iso])
            onNode(iso, downloads.path); first.wait()
            onNode(downloads, h); last.wait()
            return folder(h, 5_000, [downloads])
        }
    }
    let t = try TempDir(); defer { t.remove() }
    try t.file("Downloads/big.iso")
    let first = Latch(), last = Latch(), m = model(t, scanner: Tree(first: first, last: last))
    m.files.start()
    while m.files.tree?.children.isEmpty != false { await Task.yield() }
    m.files.toggle(try node(m, t, "Downloads/big.iso"))
    await m.clean(m.chosen(in: .files(nil)))
    first.release()
    while !m.files.isFinished(m.files.path(of: .downloads)) || m.files.root(.downloads)?.bytes != 1_000 { await Task.yield() }
    #expect(m.files.root(.downloads)?.children.isEmpty == true)
    last.release()
    await m.files.task?.value
    #expect(m.files.tree?.bytes == 1_000)
}

/// Seçili klasörün yerine aynı adla başka bir klasör gelirse seçim ona geçmez.
@MainActor @Test func selectionDoesNotCarryOverToAReplacement() async throws {
    let t = try TempDir(); defer { t.remove() }
    try film(t)
    let m = model(t)
    await m.files.scan()
    m.files.toggle(try node(m, t, "Documents/film"))
    await m.files.scan()
    #expect(m.files.selection.paths.count == 1)       // aynı klasör: seçim kalır
    try FileManager.default.moveItem(at: t.url.appendingPathComponent("Documents/film"), to: t.url.appendingPathComponent("eski"))
    try film(t)
    await m.files.scan()
    #expect(m.files.selection.paths.isEmpty)
}

/// Onaylanan liste, ekran açıkken değişen seçimden etkilenmez.
@MainActor @Test func onlyTheConfirmedListIsTrashed() async throws {
    let t = try TempDir(); defer { t.remove() }
    try film(t)
    let trash = StubTrasher(), m = model(t, trasher: trash)
    await m.files.scan()
    m.files.toggle(try node(m, t, "Documents/film/a.mov"))
    let confirmed = m.chosen(in: .files(nil))
    m.files.toggle(try node(m, t, "Documents/film/b.mov"))
    await m.clean(confirmed)
    #expect(await trash.trashed.map(\.lastPathComponent) == ["a.mov"])
    #expect(m.selection(in: .files(nil)).count == 1)
}

/// iCloud onayı bütün sayfalarda geçerlidir.
@MainActor @Test func smartFindingsAlsoNeedSyncConsent() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Logs/a.log", bytes: 10_000)
    let trash = StubTrasher(), m = model(t, trasher: trash, synced: { _ in true })
    await m.scan()
    let run = m.dryRun(m.chosen())
    #expect(run.needsSyncConsent && run.movable(includingSynced: false).isEmpty && run.movable(includingSynced: true).count == 1)
    await m.clean(m.chosen())
    #expect(await trash.trashed.isEmpty)
}

/// "En az X hemen açılır" yalnızca taşınacakları anlatır; liste değişince eski sayı kullanılmaz.
@MainActor @Test func reclaimEstimateCoversOnlyWhatWillMove() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Movies/kalir.mov", bytes: 3_000_000); try t.file("Movies/gider.mov", bytes: 1_000_000)
    let m = model(t, synced: { $0.lastPathComponent == "kalir.mov" })
    await m.files.scan()
    for name in ["kalir", "gider"] { m.files.toggle(try node(m, t, "Movies/\(name).mov")) }
    let run = m.dryRun(m.chosen(in: .files(nil)))
    let some = run.movable(includingSynced: false), all = run.movable(includingSynced: true)
    #expect(some.count == 1 && all.count == 2)
    let first = try #require(await ScanViewModel.reclaimable(some)), second = try #require(await ScanViewModel.reclaimable(all))
    #expect((1_000_000..<2_000_000).contains(try #require(first.bytes(for: some))) && first.bytes(for: all) == nil)
    #expect(try #require(second.bytes(for: all)) >= 4_000_000 && second.bytes(for: some) == nil)
}

@MainActor @Test func cancelledReclaimMeasurementGivesNoNumber() async throws {
    let t = try TempDir(); defer { t.remove() }
    let url = try t.file("a.bin", bytes: 1_000)
    let f = Finding(url: url, size: 1_000, category: .cache, confidence: .high, reason: "r", lastModified: nil)
    let task = Task { @MainActor in await ScanViewModel.reclaimable([f]) }
    task.cancel()
    #expect(await task.value == nil)
}

/// AI büyük öğeler hakkında yorum yapabilir ama seçim yapamaz.
@MainActor @Test func aiCommentsOnFilesWithoutSelecting() async throws {
    let t = try TempDir(); defer { t.remove() }
    try film(t)
    let reply = #"{"content":[{"text":"[{\"i\":0,\"confidence\":\"high\",\"reason\":\"video projesi\"}]"}]}"#
    let m = model(t, http: StubHTTP(json: reply))
    await m.files.scan()
    let profile = ProviderProfile.anthropic()
    m.settings.profiles = [profile]; m.settings.activeProfileID = profile.id; m.settings.aiEnabled = true
    let prompt = try #require(m.aiPrompt(in: .files(.documents)))
    await m.runAI(prompt)
    #expect(m.findings(for: prompt).first?.reason == "video projesi")
    #expect(m.files.selection.paths.isEmpty && m.selected.isEmpty)
}
