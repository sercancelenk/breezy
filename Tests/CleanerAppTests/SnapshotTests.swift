import AppKit
import SwiftUI
import Testing
import TestSupport
import AppModel
import Preferences
import DiskMonitor
@testable import CleanerApp

/// Ekranlar gerçek verilerle (geçici klasör) çizilir. BREEZY_SNAPSHOTS verilirse PNG olarak da yazılır.
@MainActor func render(_ view: some View, _ name: String, size: CGSize, dark: Bool) throws -> NSBitmapImageRep {
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    host.frame = CGRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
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

@MainActor func demoModel(_ t: TempDir) throws -> ScanViewModel {
    for (rel, mb) in [("Library/Caches/CocoaPods/a.bin", 14), ("Library/Caches/com.bilinmeyen.app/a.bin", 9),
                      ("Library/Caches/JetBrains/IntelliJIdea2026.2/a.bin", 22), ("Library/Logs/app.log", 3),
                      ("Library/Developer/Xcode/DerivedData/p/o.bin", 18), ("Downloads/kurulum.dmg", 6),
                      ("Documents/proje/node_modules/x/i.js", 11), ("Documents/film/a.mov", 40),
                      ("Documents/film/b.mov", 30), ("Desktop/arsiv.zip", 12)] {
        try t.file(rel, bytes: mb * 1_000_000)
    }
    try t.file("Documents/proje/package.json")
    let m = ScanViewModel(store: SettingsStore(fileURL: t.url.appendingPathComponent("s.json")),
                          secrets: InMemorySecretStore(), home: t.url, trasher: StubTrasher(), http: StubHTTP(json: "{}"),
                          readDisk: { DiskUsage(total: 494_000_000_000, free: 38_200_000_000, purgeable: 21_400_000_000) })
    m.settings.scanRoots = [t.url.appendingPathComponent("Documents").path]
    return m
}

@MainActor private func screen(_ m: ScanViewModel, _ filter: SidebarFilter = .all) -> some View {
    RootView(filter: filter).environment(m).environment(AppsMonitor())
}

@MainActor @Test func overviewRendersBeforeAndAfterAScan() async throws {
    let t = try TempDir(); defer { t.remove() }
    let m = try demoModel(t)
    await m.refreshDisk()
    let size = CGSize(width: 1180, height: 800)
    #expect(try render(screen(m), "1-ilk-acilis", size: size, dark: false).pixelsWide >= 1180)
    await m.scan()
    _ = try render(screen(m), "2-genel-bakis", size: size, dark: false)
    _ = try render(screen(m), "3-genel-bakis-koyu", size: size, dark: true)
    _ = try render(screen(m, .category(.cache)), "4-onbellekler", size: size, dark: false)
}
