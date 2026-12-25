import Foundation
import Testing
import TestSupport
import CleanerCore
@testable import DiskScanner

private func scan(_ t: TempDir, floor: Int64 = 50_000) throws -> FolderNode {
    try #require(HomeScanner(floor: floor).scan(home: t.url))
}

private func rel(_ t: TempDir, _ n: FolderNode) -> String { String(n.path.dropFirst(t.url.path.count + 1)) }

/// İki büyük dosya içeren klasör bütün olarak da görünür; içindekiler ayrıca listelenir.
@Test func folderWithTwoBigFilesIsOneItemWithItsFullSize() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Documents/film/a.mov", bytes: 200_000)
    try t.file("Documents/film/b.mov", bytes: 120_000)
    try t.file("Documents/film/not.txt", bytes: 1_000)
    let film = try #require(try scan(t).node(at: t.url.path + "/Documents/film"))
    #expect(film.kind == .folder && film.files == 3 && film.bytes >= 321_000)
    #expect(film.children.map(\.name) == ["a.mov", "b.mov"])
    #expect(film.restCount == 1)
    #expect(film.children.reduce(film.restBytes) { $0 + $1.bytes } == film.bytes)
}

/// Doğrudan Masaüstü'ne dağılmış küçük dosyalar kaybolmaz, "diğer" toplamında görünür.
@Test func looseFilesAreCountedInTheirFolder() throws {
    let t = try TempDir(); defer { t.remove() }
    for i in 0..<20 { try t.file("Desktop/\(i).png", bytes: 20_000) }
    let desktop = try #require(try scan(t).node(at: t.url.path + "/Desktop"))
    #expect(desktop.files == 20 && desktop.restCount == 20 && desktop.bytes >= 400_000)
}

@Test func nodeModulesAndGitCountTowardTheProjectButStayWhole() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("dev/p/node_modules/x/i.js", bytes: 150_000)
    try t.file("dev/p/.git/objects/pack/p.pack", bytes: 90_000)
    try t.file("dev/p/src.swift", bytes: 60_000)
    let p = try #require(try scan(t).node(at: t.url.path + "/dev/p"))
    #expect(p.bytes >= 300_000 && p.repositories == 1)
    #expect(p.children.map(\.name) == ["node_modules", ".git", "src.swift"])
    #expect(p.children[0].kind == .whole && p.children[0].children.isEmpty)
}

@Test func packagesBackupsAppDataAndBareRepositoriesAreNotOpened() throws {
    let t = try TempDir(); defer { t.remove() }
    let wholes = ["Movies/Tatil.fcpbundle", "Library/Application Support/MobileSync/Backup/abc",
                  "Library/Application Support/Signal", "Library/Containers/com.x.y", "repos/ayna.git"]
    try t.file(wholes[0] + "/Media/a.mov", bytes: 90_000)
    try t.file(wholes[1] + "/data/x.bin", bytes: 90_000)
    try t.file(wholes[2] + "/db/x.sqlite", bytes: 90_000)
    try t.file(wholes[3] + "/Data/x.bin", bytes: 90_000)
    try t.file(wholes[4] + "/objects/pack/p.pack", bytes: 90_000)
    try t.file(wholes[4] + "/HEAD"); try t.dir(wholes[4] + "/refs")
    let root = try scan(t)
    for w in wholes {
        let n = try #require(root.node(at: t.url.path + "/" + w), "\(w)")
        #expect(n.kind == .whole && n.children.isEmpty && n.bytes >= 90_000, "\(w)")
    }
}

/// Toplamlar her klasör için `du` ile birebir aynıdır; hard link iki klasördeyse üstte bir kez sayılır.
@Test func everyTotalMatchesDu() throws {
    let t = try TempDir(); defer { t.remove() }
    let a = try t.file("w/a/big.bin", bytes: 400_000)
    try t.dir("w/b")
    try FileManager.default.linkItem(at: a, to: t.url.appendingPathComponent("w/b/same.bin"))
    try FileManager.default.linkItem(at: a, to: t.url.appendingPathComponent("w/a/again.bin"))
    try t.file("w/b/.DS_Store", bytes: 6_000)
    for i in 0..<30 { try t.file("w/b/k\(i % 5)/f\(i).bin", bytes: 9_000 + i * 500) }
    try FileManager.default.createSymbolicLink(at: t.url.appendingPathComponent("w/link"), withDestinationURL: a)
    let root = try scan(t, floor: 0)
    for p in ["w", "w/a", "w/b", "w/b/k1"] {
        let url = t.url.appendingPathComponent(p)
        #expect(root.node(at: url.path)?.bytes == (try du(url)), "\(p)")
        // Silmeden önceki "değişti mi?" kontrolü iki ölçümü karşılaştırır; sayıları aynı olmalı.
        let node = try #require(root.node(at: url.path)), size = DirectorySizer.measure(url)
        #expect(node.bytes == size.bytes && node.files == size.files && node.newest == size.newest, "\(p)")
    }
}

@Test func unreadableFolderMakesEveryParentALowerBound() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Documents/x/a.bin", bytes: 90_000)
    let locked = try t.dir("Documents/x/kilitli")
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
    let root = try scan(t)
    #expect(root.unreadable == 1 && root.node(at: t.url.path + "/Documents/x")?.unreadable == 1)
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.withLock { items.append(s) } }
    var all: [String] { lock.withLock { items } }
}

@Test func resultsStreamAsFoldersFinishAndTrashIsLeftOut() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Documents/film/a.mov", bytes: 90_000)
    try t.file("Desktop/b.zip", bytes: 90_000)
    try t.file(".Trash/eski.bin", bytes: 90_000)
    let seen = Seen()
    let root = HomeScanner(floor: 50_000).scan(home: t.url) { n, parent in seen.add(n.name) }
    #expect(Set(seen.all) == ["a.mov", "film", "Documents", "b.zip", "Desktop"].filter { $0 != "a.mov" }.reduce(into: Set<String>()) { $0.insert($1) })
    #expect(root?.children.contains { $0.name == ".Trash" } == false)
}

@Test func cancelledScanReturnsNothing() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("a/b.bin", bytes: 90_000)
    let flag = CancelFlag(); flag.set()
    #expect(HomeScanner().scan(home: t.url, cancel: flag) == nil)
}

@Test func removingAnItemShrinksEveryParent() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Documents/film/a.mov", bytes: 200_000)
    try t.file("Documents/film/b.mov", bytes: 100_000)
    let root = try scan(t)
    let after = try #require(root.removing(t.url.path + "/Documents/film/a.mov"))
    let small = try #require(root.removing(t.url.path + "/Documents/film/ufak.txt", bytes: 0))
    #expect(small.bytes == root.bytes && root.removing(t.url.path) == nil)
    #expect(root.bytes - after.bytes >= 200_000 && after.files == root.files - 1)
    #expect(after.node(at: t.url.path + "/Documents/film")?.children.map(\.name) == ["b.mov"])
}

/// Tek tek tutulmayan küçük bir öğe taşınınca da üst klasörlerin toplamı doğru kalır.
@Test func removingASmallItemShrinksTheRest() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Documents/a.mov", bytes: 200_000)
    try t.file("Documents/k/b.txt", bytes: 20_000)
    let root = try scan(t), docs = t.url.path + "/Documents"
    let small = DirectorySizer.size(of: t.url.appendingPathComponent("Documents/k"))
    let after = try #require(root.removing(docs + "/k", bytes: small))
    #expect(after.bytes == root.bytes - small)
    #expect(after.node(at: docs)?.restBytes == 0)
}

@Test func dailyFoldersStayInTheTreeEvenWhenSmall() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Desktop/not.txt", bytes: 100); try t.file("ufak/not.txt", bytes: 100)
    #expect(try scan(t).children.map(\.name) == ["Desktop"])
}

@Test func nodesCarryTheIdentityOfTheMeasuredItem() throws {
    let t = try TempDir(); defer { t.remove() }
    let f = try t.file("Documents/film/a.mov", bytes: 200_000)
    let root = try scan(t)
    for u in [f, f.deletingLastPathComponent()] {
        #expect(root.node(at: u.path)?.inode == FileIdentity(of: u)?.inode)
    }
}
