import Foundation
import Testing
import TestSupport
import CleanerCore
import DiskScanner
@testable import AppModel

private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
private let gb: Int64 = 1_000_000_000

private func finding(_ t: TempDir, _ rel: String, _ size: Int64, _ c: FindingCategory, blocked: String? = nil) -> Finding {
    Finding(url: t.url.appendingPathComponent(rel), size: size, category: c, confidence: .high, reason: "gizli kalmalı", lastModified: nil,
            blockReason: blocked)
}

private func records(_ categories: [FindingCategory] = FindingCategory.allCases.filter { $0 != .large }, partial: Set<FindingCategory> = [],
                     age: TimeInterval = 3_600) -> [FindingCategory: ScanRecord] {
    Dictionary(uniqueKeysWithValues: categories.map { ($0, ScanRecord(date: now.addingTimeInterval(-age), isPartial: partial.contains($0))) })
}

private func tree(_ t: TempDir) -> LastScan.Home {
    let h = t.url.path
    let kids = [FolderNode(path: h + "/Movies", kind: .folder, bytes: 30 * gb), FolderNode(path: h + "/Documents", kind: .folder, bytes: 20 * gb, unreadable: 1),
                FolderNode(path: h + "/tek.iso", kind: .file, bytes: 2 * gb)]
    return LastScan.Home(tree: FolderNode(path: h, kind: .folder, bytes: 60 * gb, unreadable: 1, children: kids), date: now.addingTimeInterval(-60),
                         large: [kids[0]], largeThreshold: gb, isLargePartial: false)
}

private func sample(_ t: TempDir) throws -> LastScan {
    try #require(LastScan(findings: [finding(t, "Library/Caches/a", 3 * gb, .cache), finding(t, "Library/Logs/b", gb, .logs),
                                     finding(t, "Library/Caches/korunan", 9 * gb, .cache, blocked: "Korunuyor")],
                          records: records(), home: tree(t)))
}

private func store(_ t: TempDir) -> LastScanStore {
    LastScanStore(fileURL: t.url.appendingPathComponent("ayar/last-scan.json"), home: t.url)
}

@Test func savedScanComesBackWithItsAgeAndTheSameNumbers() throws {
    let t = try TempDir(); defer { t.remove() }
    let s = store(t)
    #expect(s.load(now: now) == nil)                  // dosya yok: Taranmadı
    try s.save(sample(t))
    let back = try #require(s.load(now: now))
    #expect(back == (try sample(t)))
    func summary(_ item: MenuItem, now: Date = now) -> MenuSummary? { back.summary(item, home: t.url, largeThreshold: gb, now: now) }
    let all = try #require(summary(.overview))
    #expect(all.bytes == 4 * gb && all.count == 2 && all.state == .found && all.scannedAt == now.addingTimeInterval(-3_600))
    #expect(summary(.category(.cache))?.bytes == 3 * gb)          // korunan öğe sayılmaz
    #expect(summary(.category(.xcode))?.state == .clean)
    #expect(summary(.category(.large)) == nil)
    #expect(summary(.folder(.documents))?.state == .partial && summary(.folder(.documents))?.bytes == 20 * gb)
    #expect(summary(.folder(.downloads)) == nil)
    #expect(summary(.large)?.bytes == 30 * gb && summary(.large)?.count == 1)
    #expect(summary(.overview, now: now.addingTimeInterval(2 * 86_400))?.state == .stale)
    #expect(back.folders.map(\.name) == ["Movies", "Documents"])
    #expect(back.homeAmount == DiskPart.Amount(60 * gb, isAtLeast: true))
}

/// Bir kategori hiç taranmadıysa toplam eksiktir; eşik değiştiyse büyük dosya sayısı eskidir.
@Test func incompleteTotalsAreNotShown() throws {
    let t = try TempDir(); defer { t.remove() }
    let one = try #require(LastScan(findings: [finding(t, "Library/Logs/b", gb, .logs)], records: records([.logs]), home: nil))
    #expect(one.summary(.overview, home: t.url, largeThreshold: gb, now: now) == nil)
    #expect(one.summary(.category(.logs), home: t.url, largeThreshold: gb, now: now)?.bytes == gb)
    #expect(try sample(t).summary(.large, home: t.url, largeThreshold: 5 * gb, now: now) == nil)
    let partial = try #require(LastScan(findings: [], records: records(partial: [.cache]), home: nil))
    #expect(partial.summary(.overview, home: t.url, largeThreshold: gb, now: now)?.state == .partial)
    #expect(LastScan(findings: [], records: [:], home: nil) == nil)
}

@Test func onlyThisUserCanReadTheFileAndItHoldsNothingExtra() throws {
    let t = try TempDir(); defer { t.remove() }
    let s = store(t)
    try s.save(sample(t)); try s.save(sample(t))      // üzerine yazınca da izin aynı kalır
    let mode = try FileManager.default.attributesOfItem(atPath: s.fileURL.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
    #expect(try FileManager.default.contentsOfDirectory(atPath: s.fileURL.deletingLastPathComponent().path) == ["last-scan.json"])
    let text = try String(contentsOf: s.fileURL, encoding: .utf8)
    #expect(!text.contains("gizli kalmalı") && !text.contains("korunan"))
    let raw = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    let item = try #require((raw["items"] as? [[String: Any]])?.first)
    #expect(Set(item.keys) == ["path", "bytes", "category"])
}

/// Bozuk, eski, yeni ya da elle değiştirilmiş dosya: çökme ve yanlış sayı yerine "Taranmadı".
@Test func damagedOrForeignFilesAreIgnored() throws {
    let t = try TempDir(); defer { t.remove() }
    let s = store(t)
    try s.save(sample(t))
    let good = try Data(contentsOf: s.fileURL)
    func isIgnored(_ edit: (inout [String: Any]) -> Void) throws -> Bool {
        var raw = try #require(try JSONSerialization.jsonObject(with: good) as? [String: Any])
        edit(&raw)
        try JSONSerialization.data(withJSONObject: raw).write(to: s.fileURL)
        return s.load(now: now) == nil
    }
    func items(_ raw: inout [String: Any], _ key: String, _ value: Any) {
        var list = raw["items"] as? [[String: Any]] ?? []
        list[0][key] = value
        raw["items"] = list
    }
    #expect(try !isIgnored { _ in })
    #expect(try isIgnored { $0["version"] = 0 })
    #expect(try isIgnored { $0["version"] = 2 })
    #expect(try isIgnored { $0["version"] = nil })
    #expect(try isIgnored { items(&$0, "bytes", -5) })
    #expect(try isIgnored { items(&$0, "bytes", Int64.max) })
    #expect(try isIgnored { items(&$0, "bytes", Int64.max / 2) })    // sonraki toplamı taşırırdı
    #expect(try isIgnored { items(&$0, "category", "yeni-kategori") })
    #expect(try isIgnored { items(&$0, "path", "/etc/passwd") })
    #expect(try isIgnored { items(&$0, "path", t.url.path + "/../baska/x") })
    #expect(try isIgnored { $0["items"] = [($0["items"] as! [Any])[0], ($0["items"] as! [Any])[0]] })
    #expect(try isIgnored { var h = $0["home"] as! [String: Any]; h["bytes"] = 1; $0["home"] = h })
    for junk in [Data(), Data("çöp".utf8), good.prefix(good.count / 2), Data("[]".utf8)] {
        try Data(junk).write(to: s.fileURL)
        #expect(s.load(now: now) == nil)
    }
    try good.write(to: s.fileURL)
    #expect(s.load(now: now.addingTimeInterval(-86_400)) == nil)   // kayıt gelecekten: saat değişmiş
    #expect(LastScanStore(fileURL: s.fileURL, home: URL(fileURLWithPath: "/Users/baska")).load(now: now) == nil)
}

/// Yazılamayan yer taramayı bozmaz; hata döner, çökme olmaz.
@Test func unwritablePlaceThrowsInsteadOfCrashing() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("ayar")                                // klasör yerine dosya
    #expect(throws: (any Error).self) { try store(t).save(sample(t)) }
    #expect(store(t).load(now: now) == nil)
}

/// Kayıt yerine konmuş bağlantı izlenmez, kuyruk dosyası uygulamayı bekletmez.
@Test func onlyARegularFileIsRead() throws {
    let t = try TempDir(); defer { t.remove() }
    let s = store(t)
    try s.save(sample(t))
    #expect(s.load(now: now) != nil)
    let other = s.fileURL.deletingLastPathComponent().appendingPathComponent("baska.json")
    try FileManager.default.moveItem(at: s.fileURL, to: other)
    try FileManager.default.createSymbolicLink(at: s.fileURL, withDestinationURL: other)
    #expect(s.load(now: now) == nil)
    try FileManager.default.removeItem(at: s.fileURL)
    #expect(mkfifo(s.fileURL.path, 0o600) == 0)
    #expect(s.load(now: now) == nil)
}
