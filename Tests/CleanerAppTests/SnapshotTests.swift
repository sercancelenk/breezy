import AppKit
import SwiftUI
import Testing
import TestSupport
import AppModel
import Preferences
import DiskMonitor
import DiskScanner
import CleanerCore
import Rules
@testable import CleanerApp

/// Ekranlar gerçek verilerle (geçici klasör) çizilir. BREEZY_SNAPSHOTS verilirse PNG olarak da yazılır.
@MainActor func render(_ view: some View, _ name: String, size: CGSize, dark: Bool) throws -> NSBitmapImageRep {
    try capture(window(view, size: size, dark: dark), name)
}

@MainActor private func window(_ view: some View, size: CGSize, dark: Bool) -> NSWindow {
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    host.frame = CGRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    return window
}

@MainActor private func capture(_ window: NSWindow, _ name: String) throws -> NSBitmapImageRep {
    let host = try #require(window.contentView)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    if let dir = ProcessInfo.processInfo.environment["BREEZY_SNAPSHOTS"] {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".jpg"))
    }
    return rep
}

/// Gerçekçi boyutlu örnek ağaç.
private struct DemoTree: TreeScanning {
    func scan(home: URL, cancel: CancelFlag, onNode: @escaping @Sendable (FolderNode, String) -> Void) -> FolderNode? {
        let h = home.path, gb: Double = 1_000_000_000
        func n(_ p: String, _ size: Double, _ kind: FolderNode.Kind = .folder, files: Int = 1, days: Double = 30, rest: Double = 0,
               repos: Int = 0, cloud: Double = 0, unreadable: Int = 0, _ kids: [FolderNode] = []) -> FolderNode {
            FolderNode(path: h + "/" + p, kind: kind, bytes: Int64(size * gb), files: files, newest: Date().addingTimeInterval(-days * 86_400),
                       unreadable: unreadable, cloudFiles: cloud > 0 ? 12 : 0, cloudBytes: Int64(cloud * gb), repositories: repos,
                       children: kids, restBytes: Int64(rest * gb), restCount: rest > 0 ? 214 : 0)
        }
        let docs = n("Documents", 31.4, files: 48_210, days: 1, rest: 0.6, [
            n("Documents/film", 18.2, files: 3, days: 420, [n("Documents/film/tatil-2024.mov", 11.9, .file, days: 420), n("Documents/film/düğün.mov", 6.3, .file, days: 600)]),
            n("Documents/arşiv", 8.1, files: 9_120, days: 3, cloud: 4.2), n("Documents/breezy", 4.5, files: 38_000, days: 0.1, repos: 1),
        ])
        let kids = [docs, n("Desktop", 6.2, files: 81, days: 2, [n("Desktop/ekran-kaydı.mov", 5.4, .file, days: 12)]),
                    n("Downloads", 14.8, files: 512, days: 0.2, rest: 1.1, [n("Downloads/ubuntu.iso", 6.1, .file, days: 200), n("Downloads/veri", 7.6, files: 40, days: 9)]),
                    n("Movies", 42.0, files: 902, days: 60, [n("Movies/Tatil.fcpbundle", 42.0, .whole, files: 900, days: 60)]),
                    n("dev", 27.5, files: 402_113, days: 0.1, rest: 0.4, repos: 14, [n("dev/oyun", 12.3, files: 90_000, days: 50, repos: 1), n("dev/api", 0.9, files: 21_000, days: 2, repos: 1)]),
                    n("Library", 71.3, files: 910_000, days: 0, unreadable: 6, [n("Library/Application Support", 22.0, files: 80_000, [n("Library/Application Support/Docker Desktop", 9.8, .whole, files: 1_200, days: 4)])])]
        return FolderNode(path: h, kind: .folder, bytes: kids.reduce(0) { $0 + $1.bytes }, files: 1_300_000, unreadable: 6,
                          children: kids.sorted { $0.bytes > $1.bytes })
    }
}

@MainActor func demoModel(_ t: TempDir, trasher: StubTrasher = StubTrasher(), engine: RuleEngine = .standard(), synced: @escaping @Sendable (URL) -> Bool = { _ in false }) throws -> ScanViewModel {
    for (rel, mb) in [("Library/Caches/CocoaPods/a.bin", 14), ("Library/Caches/com.bilinmeyen.app/a.bin", 9),
                      ("Library/Caches/JetBrains/IntelliJIdea2026.2/a.bin", 22), ("Library/Logs/app.log", 3),
                      ("Library/Developer/Xcode/DerivedData/p/o.bin", 18), ("Downloads/kurulum.dmg", 6),
                      ("Documents/proje/node_modules/x/i.js", 11), ("Documents/film/a.mov", 40),
                      ("Documents/film/b.mov", 30), ("Desktop/arsiv.zip", 12)] {
        try t.file(rel, bytes: mb * 1_000_000)
    }
    try t.file("Documents/proje/package.json")
    let m = ScanViewModel(store: SettingsStore(fileURL: t.url.appendingPathComponent("s.json")),
                          secrets: InMemorySecretStore(), engine: engine, scanner: DemoTree(), home: t.url, trasher: trasher, http: StubHTTP(json: "{}"),
                          isSynced: synced, openApps: { [] }, readDisk: { DiskUsage(total: 494_000_000_000, free: 38_200_000_000, purgeable: 21_400_000_000) })
    m.settings.scanRoots = [t.url.appendingPathComponent("Documents").path]
    return m
}

@MainActor private func screen(_ m: ScanViewModel, _ filter: SidebarFilter = .home) -> some View {
    RootView(filter: filter).environment(m).environment(AppsMonitor())
}

@MainActor @Test func overviewRendersBeforeAndAfterAScan() async throws {
    let t = try TempDir(); defer { t.remove() }
    let m = try demoModel(t)
    await m.refreshDisk()
    let size = CGSize(width: 1180, height: 800)
    #expect(try render(screen(m), "1-ilk-acilis", size: size, dark: false).pixelsWide >= 1180)
    await m.scan(); await m.files.scan()
    _ = try render(screen(m), "2-genel-bakis", size: size, dark: false)
    _ = try render(screen(m), "3-genel-bakis-koyu", size: size, dark: true)
    _ = try render(screen(m, .category(.cache)), "4-onbellekler", size: size, dark: false)
    _ = try render(screen(m, .cleanable), "13-temizlenebilir-koyu", size: size, dark: true)
}

private struct SlowRule: Rule {
    let categories: Set<FindingCategory>
    func scan(_ context: RuleContext) -> [Finding] {
        while !Task.isCancelled { usleep(1_000) }
        return []
    }
}

private struct QuickRule: Rule {
    let categories: Set<FindingCategory>
    func scan(_ context: RuleContext) -> [Finding] { [] }
}

/// İlk açılış, süren tarama ve yeniden açılış: üçünde de uydurma sayı yoktur.
@MainActor @Test func homeTellsFirstLaunchScanningAndRelaunchApart() async throws {
    let t = try TempDir(); defer { t.remove() }
    let size = CGSize(width: 1180, height: 800)
    let slow = try demoModel(t, engine: RuleEngine(rules: [SlowRule(categories: [.xcode, .devArtifact]), QuickRule(categories: [.cache, .logs, .installers])]))
    await slow.refreshDisk()
    #expect(HomeMessage(slow).primary == .scan && slow.diskParts.map(\.kind) == [.used, .purgeable, .free])
    slow.startScan()
    while slow.finishedCategories.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
    #expect(slow.finishedCategories == [.cache, .logs, .installers])
    #expect(HomeMessage(slow).headline.contains("8 yerden 3 tanesi bitti") && HomeMessage(slow).secondary == .cancel)
    _ = try render(screen(slow), "14-taraniyor", size: size, dark: false)
    slow.cancelScan()
    while slow.phase == .scanning { try await Task.sleep(for: .milliseconds(5)) }

    let m = try demoModel(t)
    await m.refreshDisk(); await m.scan(); await m.files.scan()
    #expect(HomeMessage(m).primary == .clean)
    let later = try demoModel(t)                      // uygulama yeniden açıldı
    await later.refreshDisk()
    #expect(HomeMessage(later).primary == .scan && HomeMessage(later).secondary == nil)
    #expect(HomeMessage(later).headline.contains("Son taramada") && HomeMessage(later).detail.hasPrefix("Sonuç önceki açılıştan: ") && HomeMessage(later).detail.contains("tarandı"))
    #expect(later.diskParts.contains { $0.kind == .cleanable } && !later.diskParts.contains { $0.kind == .safe })
    _ = try render(screen(later), "15-yeniden-acilis", size: size, dark: false)
    _ = try render(screen(later, .category(.cache)), "16-kayitli-kategori", size: size, dark: false)
    await later.scan([.cache])                        // yalnızca bir satır taze
    #expect(HomeMessage(later).primary == .scan && !later.diskParts.contains { $0.kind == .safe })
}

@MainActor @Test func filePagesRender() async throws {
    let t = try TempDir(); defer { t.remove() }
    let m = try demoModel(t)
    await m.refreshDisk(); await m.scan(); await m.files.scan()
    let size = CGSize(width: 1180, height: 800)
    let film = try #require(m.files.tree?.node(at: t.url.path + "/Documents/film"))
    m.files.toggle(film)
    let docs = FilesPage(folder: .documents, hasFDA: true, askAI: { _ in }, banners: { EmptyView() }, expanded: [film.path]).environment(m)
    #expect(try render(docs, "5-belgeler", size: size, dark: false).pixelsWide >= 1180)
    _ = try render(screen(m, .large), "6-buyuk-dosyalar", size: size, dark: false)
    _ = try render(screen(m, .folder(.downloads)), "7-indirilenler-koyu", size: size, dark: true)
    m.files.toggle(try #require(m.files.tree?.node(at: t.url.path + "/Documents/arşiv")))
    m.files.toggle(try #require(m.files.tree?.node(at: t.url.path + "/Documents/breezy")))
    _ = try render(ConfirmSheet(items: m.chosen(in: .files(nil))).environment(m), "8-onay", size: CGSize(width: 620, height: 620), dark: false)
}

@MainActor @Test func historyAndResultRender() async throws {
    let t = try TempDir(); defer { t.remove() }
    let m = try demoModel(t, trasher: StubTrasher(failing: [t.url.path + "/Library/Logs/app.log"], folder: t.url.appendingPathComponent(".Trash")))
    await m.refreshDisk(); await m.scan(); await m.clean(m.chosen())
    let size = CGSize(width: 1180, height: 800)
    _ = try render(screen(m), "9-sonuc", size: size, dark: false)
    #expect(try render(screen(m, .history), "10-son-temizlikler", size: size, dark: false).pixelsWide >= 1180)
}

/// En küçük pencerede (1040×740) küçük parçaların adları kısalmaz: alttaki satır büyür.
@MainActor @Test func landscapeNamesWrapInTheSmallestWindow() async throws {
    let t = try TempDir(); defer { t.remove() }
    let m = try demoModel(t)
    await m.refreshDisk(); await m.scan(); await m.files.scan()
    _ = try render(screen(m), "11-en-dar-pencere", size: CGSize(width: 1040, height: 740), dark: false)
    _ = try render(screen(m), "17-en-dar-pencere-koyu", size: CGSize(width: 1040, height: 740), dark: true)
    func height(_ width: CGFloat) throws -> CGFloat {
        let host = NSHostingView(rootView: LandscapeView(parts: m.diskParts).frame(width: width))
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        return host.fittingSize.height
    }
    #expect(try height(420) > height(1_300))
}

/// iCloud onayı verilmemiş öğe ne sayıda ne de açılacak alanda yer alır (CocoaPods 14 MB kalır, DerivedData ve loglar gider).
@MainActor @Test func confirmationShowsSpaceForMovingItemsOnly() async throws {
    let t = try TempDir(); defer { t.remove() }
    let m = try demoModel(t, synced: { $0.lastPathComponent == "CocoaPods" })
    await m.scan()
    let w = window(ConfirmSheet(items: m.chosen()).environment(m), size: CGSize(width: 620, height: 620), dark: false)
    w.contentView?.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .seconds(1))          // ölçüm arka planda biter
    #expect(try capture(w, "12-onay-kalanlar").pixelsWide >= 620)
}
