import Foundation
import Testing
import TestSupport
import CleanerCore
import DiskMonitor
import Preferences
import Cleaning
@testable import AppModel

private final class FreeSpace: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = 40
    var free: Int64 { get { lock.withLock { value } } set { lock.withLock { value = newValue } } }
}

@MainActor private func model(_ t: TempDir, _ space: FreeSpace = FreeSpace()) -> ScanViewModel {
    ScanViewModel(store: SettingsStore(fileURL: t.url.appendingPathComponent("ayar/s.json")), secrets: InMemorySecretStore(), home: t.url,
                  trasher: StubTrasher(folder: t.url.appendingPathComponent(".Trash")), http: StubHTTP(json: "{}"),
                  openApps: { [] }, readDisk: { DiskUsage(total: 100, free: space.free) })
}

@MainActor @Test func cleanedItemsCanBeRestoredAfterRelaunch() async throws {
    let t = try TempDir(); defer { t.remove() }
    let log = try t.file("Library/Logs/a.log", bytes: 10_000)
    let m = model(t)
    await m.scan(); await m.clean(m.chosen())
    #expect(!FileManager.default.fileExists(atPath: log.path))
    let later = model(t)                              // uygulama yeniden açıldı
    let item = try #require(later.history.first?.items.first)
    #expect(await later.restore(item) == nil)
    #expect(FileManager.default.fileExists(atPath: log.path) && later.history.isEmpty && model(t).history.isEmpty)
    #expect(await later.restore(item) != nil)         // ikinci kez geri alınamaz
}

/// Gerçek kazanç Çöp Kutusu boşalınca söylenir; taşımak tek başına yer açmaz.
@MainActor @Test func realGainIsReportedOnlyAfterTheTrashIsEmptied() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Logs/a.log", bytes: 10_000)
    let space = FreeSpace(), m = model(t, space)
    await m.scan(); await m.clean(m.chosen())
    space.free = 41
    await m.refreshDisk()
    #expect(m.gain == nil)
    try FileManager.default.removeItem(at: t.url.appendingPathComponent(".Trash"))
    space.free = 60
    await m.refreshDisk()
    #expect(m.gain == SpaceGain(before: 40, after: 60))
    m.dismissGain()
    await m.refreshDisk()
    #expect(m.gain == nil)
}

@MainActor @Test func restoringIsNotMistakenForEmptyingTheTrash() async throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Logs/a.log", bytes: 10_000)
    let m = model(t)
    await m.scan(); await m.clean(m.chosen())
    _ = await m.restore(try #require(m.history.first?.items.first))
    await m.refreshDisk()
    #expect(m.gain == nil)
}

@MainActor @Test func finderPutBackIsNotReportedAsAGain() async throws {
    let t = try TempDir(); defer { t.remove() }
    let log = try t.file("Library/Logs/a.log", bytes: 10_000)
    let m = model(t)
    await m.scan(); await m.clean(m.chosen())
    try FileManager.default.moveItem(atPath: try #require(m.history.first?.items.first?.trashed), toPath: log.path)
    await m.refreshDisk()
    #expect(m.gain == nil)
}
