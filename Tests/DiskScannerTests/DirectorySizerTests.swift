import Foundation
import Testing
import TestSupport
@testable import DiskScanner

@Test func sumsAllocatedSizeOfNestedFiles() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("d/a.bin", bytes: 10_000)
    try t.file("d/sub/b.bin", bytes: 5_000)
    #expect(DirectorySizer.size(of: t.url.appendingPathComponent("d")) >= 15_000)
}

@Test func missingAndEmptyAreZero() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.dir("empty")
    #expect(DirectorySizer.size(of: t.url.appendingPathComponent("empty")) == 0)
    #expect(DirectorySizer.size(of: t.url.appendingPathComponent("nope")) == 0)
}

@Test func singleFileUsesItsOwnSize() throws {
    let t = try TempDir(); defer { t.remove() }
    let f = try t.file("one.bin", bytes: 9_000)
    #expect(DirectorySizer.size(of: f) >= 9_000)
}

@Test func symlinksAreNotFollowedWhenSizing() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("big/x.bin", bytes: 100_000)
    try t.file("d/a.bin", bytes: 5_000)
    try FileManager.default.createSymbolicLink(at: t.url.appendingPathComponent("d/link"),
                                               withDestinationURL: t.url.appendingPathComponent("big"))
    let size = DirectorySizer.size(of: t.url.appendingPathComponent("d"))
    #expect(size >= 5_000 && size < 50_000)
}

@Test func parallelMapReturnsEveryItemsResults() {
    let out = Parallel.map(Array(1...50)) { n, _ in [n, n * 10] }
    #expect(out.sorted() == (1...50).flatMap { [$0, $0 * 10] }.sorted())
}

@Test func parallelMapStopsPickingWorkWhenCancelled() {
    let flag = CancelFlag()
    let out = Parallel.map(Array(1...200), cancel: flag) { n, f -> [Int] in
        if n == 1 { f.set() }
        return [n]
    }
    #expect(out.count < 200)
}

private func du(_ url: URL) throws -> Int64 {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/du"); p.arguments = ["-sk", url.path]
    p.standardOutput = pipe
    try p.run()
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    return Int64(text.split(separator: "\t")[0])! * 1024
}

/// Hard link bir kez sayılır, seyrek dosya kapladığı kadar; sonuç `du` ile aynıdır.
@Test func matchesDuForHardLinksAndSparseFiles() throws {
    let t = try TempDir(); defer { t.remove() }
    let a = try t.file("d/a.bin", bytes: 1_000_000)
    try FileManager.default.linkItem(at: a, to: t.url.appendingPathComponent("d/b.bin"))
    let sparse = try t.file("d/s.raw", bytes: 0)
    let h = try FileHandle(forWritingTo: sparse); try h.truncate(atOffset: 500_000_000); try h.close()
    let d = t.url.appendingPathComponent("d")
    let r = DirectorySizer.measure(d)
    #expect(r.bytes == (try du(d)))
    #expect(r.files == 2 && r.isComplete && r.unreadable == 0)
}

@Test func unreadableFoldersAreCountedNotHidden() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("d/a.bin", bytes: 5_000)
    let locked = try t.dir("d/kilitli")
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
    let r = DirectorySizer.measure(t.url.appendingPathComponent("d"))
    #expect(r.bytes >= 5_000 && r.unreadable == 1)
}
