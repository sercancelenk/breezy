import Foundation
import Testing
import TestSupport
import CleanerCore
import DiskScanner
import Safety
@testable import Cleaning

/// Gerçek (geçici) bir dosyayı taranmış gibi tanımlar.
private func item(_ t: TempDir, _ rel: String, bytes: Int = 10, impact: Impact = .routine) throws -> Finding {
    let url = try t.file(rel, bytes: bytes)
    let size = DirectorySizer.measure(url)
    return Finding(url: url, size: Int64(bytes), category: .cache, confidence: .high, reason: "r", lastModified: nil,
                   impact: impact, fileCount: size.files, identity: FileIdentity(of: url), newest: size.newest)
}

private let evil = Finding(url: URL(fileURLWithPath: "/usr/lib"), size: 99, category: .cache, confidence: .high, reason: "r", lastModified: nil)
private let personal = Impact(regeneration: .never, risk: .medium, note: "", userData: true)

private func cleaner(_ t: TempDir, _ trasher: any Trasher, excluded: Set<String> = [], apps: [OpenApp] = []) -> Cleaner {
    Cleaner(gate: SafetyGate(home: t.url, excludedPaths: excluded), trasher: trasher, openApps: { apps })
}

@Test func dryRunSeparatesRejected() throws {
    let t = try TempDir(); defer { t.remove() }
    let ok = try item(t, "Library/Caches/a")
    let run = cleaner(t, StubTrasher()).preview([ok, evil])
    #expect(run.allowed == [ok] && run.rejected.map(\.id) == [evil.id] && run.rejected[0].isBlocked && run.totalBytes == 10)
}

@Test func cleanReportsPartialFailuresWithoutStopping() async throws {
    let t = try TempDir(); defer { t.remove() }
    let a = try item(t, "Library/Caches/a"), b = try item(t, "Library/Caches/b", bytes: 20), c = try item(t, "Library/Caches/c", bytes: 40)
    let stub = StubTrasher(failing: [b.url.path])
    let report = await cleaner(t, stub).clean([a, b, c, evil])
    #expect(report.trashed == [a, c])
    #expect(report.reclaimedBytes == 50 && report.receipt.items.map(\.original) == [a.url.path, c.url.path])
    #expect(Set(report.failures.map(\.finding.id)) == [b.id, evil.id])
    #expect(report.failures.first { $0.finding.id == b.id }?.message == "izin reddedildi")
    #expect(await stub.trashed == [a.url, c.url])   // /usr/lib'e dokunulmadı
}

/// Son kontrol taramaya güvenmez: içinde hariç yer olan öğe silme anında da reddedilir.
@Test func cleanerItselfRefusesParentsOfExcludedFolders() async throws {
    let t = try TempDir(); defer { t.remove() }
    let parent = try item(t, "Library/Caches/a")
    let stub = StubTrasher()
    let report = await cleaner(t, stub, excluded: [parent.url.path + "/keep"]).clean([parent])
    #expect(report.trashed.isEmpty && report.failures.first?.message.contains("keep") == true)
    #expect(await stub.trashed.isEmpty)
}

/// Taramadan sonra aynı yola başka bir öğe geldiyse o silinmez; öğe kaybolduysa listeden düşer.
@Test func replacedOrMissingItemsAreSkipped() async throws {
    let t = try TempDir(); defer { t.remove() }
    let a = try item(t, "Library/Caches/a"), b = try item(t, "Library/Caches/b")
    try FileManager.default.moveItem(at: a.url, to: t.url.appendingPathComponent("eski-a"))
    try t.file("Library/Caches/a", bytes: 10)
    try FileManager.default.removeItem(at: b.url)
    let stub = StubTrasher(), report = await cleaner(t, stub).clean([a, b])
    #expect(await stub.trashed.isEmpty)
    #expect(report.failures.map(\.isGone) == [false, true] && report.failures[0].message.contains("başka bir öğe"))
}

/// Kişisel klasöre taramadan sonra dosya eklendiyse (tarihi eski bile olsa) klasör taşınmaz. Önbellekte bu olağandır.
@Test func personalFoldersThatGrewAreSkippedButCachesAreNot() async throws {
    let t = try TempDir(); defer { t.remove() }
    func folder(_ rel: String, _ impact: Impact) throws -> Finding {
        let url = try t.file(rel + "/ilk.bin", bytes: 5_000).deletingLastPathComponent()
        let size = DirectorySizer.measure(url)
        return Finding(url: url, size: size.bytes, category: .large, confidence: .low, reason: "r", lastModified: nil, impact: impact,
                       fileCount: size.files, identity: FileIdentity(of: url), newest: size.newest)
    }
    let photos = try folder("Pictures/tatil", personal), viewed = try folder("Pictures/bakilan", personal), cache = try folder("Library/Caches/x", .routine)
    try t.file("Pictures/tatil/eski-foto.heic", bytes: 9_000); try t.setModified("Pictures/tatil/eski-foto.heic", daysAgo: 900)
    try t.file("Pictures/bakilan/.DS_Store", bytes: 6_000)          // Finder'da bakmak değişiklik sayılmaz
    try t.file("Library/Caches/x/yeni.bin", bytes: 9_000)
    let stub = StubTrasher(), report = await cleaner(t, stub).clean([photos, viewed, cache])
    #expect(await stub.trashed.map(\.lastPathComponent) == ["bakilan", "x"])
    #expect(report.failures.first?.message.contains("değişti") == true)
}

@Test func openAppsProtectTheirOwnDataOnly() throws {
    let t = try TempDir(); defer { t.remove() }
    let chrome = OpenApp(bundleID: "com.google.Chrome", name: "Google Chrome"), idea = OpenApp(bundleID: "com.jetbrains.intellij", name: "IntelliJ IDEA")
    let signal = OpenApp(bundleID: "org.whispersystems.signal-desktop", name: "Signal"), xcode = OpenApp(bundleID: "com.apple.dt.Xcode", name: "Xcode")
    let game = OpenApp(bundleID: "x.oyun", name: "Oyun", bundlePath: t.url.path + "/Applications/Oyun.app")
    func user(_ rel: String, _ c: FindingCategory = .cache) -> String? {
        let f = Finding(url: t.url.appendingPathComponent(rel), size: 1, category: c, confidence: .high, reason: "r", lastModified: nil)
        return AppInUse.user(of: f, home: t.url, among: [chrome, idea, signal, xcode, game])?.name
    }
    #expect(user("Library/Caches/Google") == "Google Chrome" && user("Library/Caches/com.google.Chrome") == "Google Chrome")
    #expect(user("Library/Caches/JetBrains") == "IntelliJ IDEA" && user("Library/Application Support/Signal") == "Signal")
    #expect(user("Library/Group Containers/U68739.org.whispersystems.signal-desktop") == "Signal")
    #expect(user("Library/Developer/Xcode/DerivedData", .xcode) == "Xcode" && user("Applications") == "Oyun")
    #expect(user("Library/Caches/com.google.Chromebook") == nil && user("Library/Caches/CocoaPods") == nil)
    #expect(user("Library/Logs/Signal", .logs) == nil && user("Documents/Signal") == nil)
}

@Test func openAppIsWarnedAboutAndThenSkipped() async throws {
    let t = try TempDir(); defer { t.remove() }
    let f = try item(t, "Library/Caches/com.google.Chrome")
    let stub = StubTrasher(), c = cleaner(t, stub, apps: [OpenApp(bundleID: "com.google.Chrome", name: "Google Chrome")])
    #expect(c.preview([f]).allowed.first?.warnings.first?.contains("Google Chrome açık") == true)
    let report = await c.clean([f])
    #expect(await stub.trashed.isEmpty)
    #expect(report.failures.first?.message.contains("kapatıp") == true)
}

// MARK: Geri alma

private func trashed(_ t: TempDir, _ rel: String) async throws -> Receipt.Item {
    let f = try item(t, rel)
    let report = await cleaner(t, StubTrasher(folder: t.url.appendingPathComponent(".Trash"))).clean([f])
    return try #require(report.receipt.items.first)
}

@Test func restoringPutsTheItemBackEvenIfItsFolderIsGone() async throws {
    let t = try TempDir(); defer { t.remove() }
    let i = try await trashed(t, "Documents/film/a.mov")
    #expect(i.isInTrash && !FileManager.default.fileExists(atPath: i.original))
    try FileManager.default.removeItem(at: t.url.appendingPathComponent("Documents/film"))
    try Restorer(home: t.url).restore(i)
    #expect(FileIdentity(of: URL(fileURLWithPath: i.original)) == i.identity && !i.isInTrash)
}

@Test func restoringNeverOverwritesAndExplainsWhy() async throws {
    let t = try TempDir(); defer { t.remove() }
    let i = try await trashed(t, "Documents/a.mov")
    let new = try t.file("Documents/a.mov", bytes: 777)
    #expect(throws: Restorer.Failure.occupied) { try Restorer(home: t.url).restore(i) }
    #expect(try Data(contentsOf: new).count == 777 && i.isInTrash)
    try FileManager.default.removeItem(at: URL(fileURLWithPath: try #require(i.trashed)))
    #expect(throws: Restorer.Failure.notInTrash) { try Restorer(home: t.url).restore(i) }
    let outside = Receipt.Item(original: "/usr/local/x", trashed: new.path, bytes: 1, identity: FileIdentity(of: new))
    #expect(throws: Restorer.Failure.unknownPlace) { try Restorer(home: t.url).restore(outside) }
}

@Test func historyKeepsTheLatestCleansAndSurvivesDamage() throws {
    let t = try TempDir(); defer { t.remove() }
    let store = CleanHistory(fileURL: t.url.appendingPathComponent("a/history.json"))
    let all = (0..<60).map { Receipt(date: Date(timeIntervalSince1970: Double($0)), items: [.init(original: "/h/\($0)", trashed: nil, bytes: 1, identity: nil)]) }
    try store.save(all)
    #expect(store.load() == Array(all.prefix(50)))
    try Data("bozuk".utf8).write(to: t.url.appendingPathComponent("a/history.json"))
    #expect(store.load().isEmpty)
}

// MARK: Gerçek kazanç

/// Kopyalanan (clone) dosya alan açmaz; hard link'in alanı bütün adları seçiliyse açılır.
@Test func reclaimCountsOnlyBlocksThatWillBeFreed() throws {
    let t = try TempDir(); defer { t.remove() }
    let bytes = 4_000_000
    let random = Data((0..<bytes / 8).flatMap { _ in withUnsafeBytes(of: UInt64.random(in: 0 ... .max), Array.init) })
    func write(_ rel: String) throws -> URL {
        let u = try t.file(rel); try random.write(to: u)
        let h = try FileHandle(forWritingTo: u); try h.synchronize(); try h.close()
        return u
    }
    let alone = try write("tek/a.bin")
    #expect(Reclaim.atLeast(alone.deletingLastPathComponent()) >= Int64(bytes))
    let source = try write("kaynak/a.bin")
    try t.dir("kopya")
    let copy = t.url.appendingPathComponent("kopya/a.bin")
    #expect(clonefile(source.path, copy.path, 0) == 0)
    #expect(Reclaim.atLeast(copy) < 100_000 && DirectorySizer.size(of: copy) >= Int64(bytes))
    let linked = try write("bag/a.bin")
    try FileManager.default.linkItem(at: linked, to: t.url.appendingPathComponent("bag/b.bin"))
    #expect(Reclaim.atLeast(linked) == 0)
    #expect(Reclaim.atLeast(linked.deletingLastPathComponent()) >= Int64(bytes))
}
