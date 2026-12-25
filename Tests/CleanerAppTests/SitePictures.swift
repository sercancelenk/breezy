import AppKit
import SwiftUI
import Testing
import TestSupport
import AI
import AppModel
import CleanerCore
import DiskMonitor
import DiskScanner
import Preferences
import Rules
import Safety
@testable import CleanerApp

// Tanıtım sayfasının ekran görüntüleri: uygulamanın gerçek görünümleri, uydurma verilerle.
// Yalnızca BREEZY_SITE_PICTURES (çıktı klasörü) ve CFFIXED_USER_HOME (boş, sahte ev klasörü) verilince çalışır:
//   CFFIXED_USER_HOME=/tmp/ev BREEZY_SITE_PICTURES=/tmp/cikti swift test --filter sitePictures

private let output = ProcessInfo.processInfo.environment["BREEZY_SITE_PICTURES"]
private let fakeHome = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]

/// Ekran ölçeği 1 olan makinede de Retina çözünürlüğünde çizdirir.
private final class RetinaWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

private func gb(_ n: Double) -> Int64 { Int64((n * 1_000_000_000).rounded()) }

/// Boyutların toplamı her düzeyde tutar.
private struct SiteTree: TreeScanning {
    func scan(home: URL, cancel: CancelFlag, onNode: @escaping @Sendable (FolderNode, String) -> Void) -> FolderNode? {
        let root = home.path
        func n(_ p: String, _ size: Double, _ kind: FolderNode.Kind = .folder, files: Int = 1, days: Double = 30, rest: Double = 0, restCount: Int = 0,
               repos: Int = 0, cloud: Double = 0, _ kids: [FolderNode] = []) -> FolderNode {
            FolderNode(path: root + "/" + p, kind: kind, bytes: gb(size), files: files, newest: Date().addingTimeInterval(-days * 86_400),
                       cloudFiles: cloud > 0 ? 12 : 0, cloudBytes: gb(cloud), repositories: repos,
                       children: kids.sorted { $0.bytes > $1.bytes }, restBytes: gb(rest), restCount: restCount)
        }
        let film: [FolderNode] = [n("Documents/film/tatil-2024.mov", 6.1, .file, days: 420), n("Documents/film/doğum-günü.mov", 3.3, .file, days: 600)]
        let documents: [FolderNode] = [
            n("Documents/film", 9.4, files: 2, days: 420, film),
            n("Documents/arşiv", 8.1, files: 9_120, days: 40, cloud: 4.2),
            n("Documents/projeler", 2.6, files: 11_830, days: 1),
            n("Documents/sunumlar", 1.9, files: 314, days: 75),
        ]
        let downloads: [FolderNode] = [
            n("Downloads/ubuntu-24.04.iso", 6.1, .file, days: 200), n("Downloads/veri-seti", 4.2, files: 340, days: 9),
            n("Downloads/fotoğraf-yedeği", 3.4, files: 75, days: 130),
        ]
        let oyun: [FolderNode] = [n("dev/oyun/assets", 6.2, files: 3_100, days: 95), n("dev/oyun/node_modules", 1.2, files: 41_000, days: 90)]
        let ml: [FolderNode] = [n("dev/ml/.venv", 2.8, files: 61_000, days: 120), n("dev/ml/model", 1.5, files: 18, days: 120)]
        let web: [FolderNode] = [n("dev/web/node_modules", 2.1, files: 98_000, days: 3)]
        let api: [FolderNode] = [n("dev/api/target", 3.4, files: 52_000, days: 45)]
        let dev: [FolderNode] = [
            n("dev/oyun", 9.8, files: 64_200, days: 50, rest: 2.4, restCount: 480, repos: 1, oyun),
            n("dev/web", 5.9, files: 151_000, days: 0.1, rest: 3.8, restCount: 610, repos: 1, web),
            n("dev/api", 5.6, files: 88_000, days: 4, rest: 2.2, restCount: 390, repos: 1, api),
            n("dev/ml", 4.6, files: 98_882, days: 20, rest: 0.3, restCount: 55, repos: 1, ml),
        ]
        let caches: [FolderNode] = SiteTree.caches.map { item in n("Library/Caches/" + item.key, item.value, files: 900) }
        let xcode: [FolderNode] = [
            n("Library/Developer/Xcode/DerivedData", 11.6, files: 140_000), n("Library/Developer/Xcode/iOS DeviceSupport", 5.2, files: 30_000),
            n("Library/Developer/Xcode/Archives", 1.8, files: 10_000),
        ]
        let simulator: [FolderNode] = [n("Library/Developer/CoreSimulator/Caches", 2.4, files: 20_000)]
        let developer: [FolderNode] = [
            n("Library/Developer/Xcode", 18.6, files: 180_000, xcode), n("Library/Developer/CoreSimulator", 2.4, files: 20_000, simulator),
        ]
        let docker: [FolderNode] = [n("Library/Application Support/Docker Desktop", 8.6, .whole, files: 1_200, days: 4)]
        let library: [FolderNode] = [
            n("Library/Application Support", 17.2, files: 80_000, rest: 8.6, restCount: 700, docker),
            n("Library/Caches", 12.9, files: 190_000, rest: 0.2, restCount: 40, caches),
            n("Library/Developer", 22.7, files: 210_000, rest: 1.7, restCount: 60, developer),
            n("Library/Logs", 0.4, files: 1_400),
        ]
        let kids: [FolderNode] = [
            n("Documents", 22.6, files: 21_480, days: 1, rest: 0.6, restCount: 214, documents),
            n("Desktop", 3.9, files: 81, days: 2, rest: 0.8, restCount: 80, [n("Desktop/ekran-kaydı.mov", 3.1, .file, days: 12)]),
            n("Downloads", 14.8, files: 512, days: 0.2, rest: 1.1, restCount: 96, downloads),
            n("Movies", 31.0, files: 902, days: 60, [n("Movies/Tatil.fcpbundle", 31.0, .whole, files: 902, days: 60)]),
            n("dev", 26.3, files: 402_113, days: 0.1, rest: 0.4, restCount: 31, repos: 4, dev),
            n("Library", 58.4, files: 610_000, days: 0, rest: 5.2, restCount: 1_900, library),
        ]
        return FolderNode(path: root, kind: .folder, bytes: kids.reduce(0) { $0 + $1.bytes }, files: kids.reduce(0) { $0 + $1.files },
                          children: kids.sorted { $0.bytes > $1.bytes })
    }

    static let caches: [String: Double] = [
        "JetBrains": 3.1, "com.google.Chrome": 2.3, "CocoaPods": 1.9, "com.spotify.client": 1.7, "Homebrew": 1.4, "ms-playwright": 1.3,
        "com.apple.dt.Xcode": 0.6, "com.ornek.notlar": 0.4,
    ]
    /// Kuralların bulacağı öğeler ve ağaçtakiyle aynı boyutları.
    static let found: [String: Double] = Dictionary(uniqueKeysWithValues: caches.map { ("Library/Caches/" + $0.key, $0.value) }).merging([
        "Library/Logs/Homebrew": 0.1, "Library/Logs/CoreSimulator": 0.3,
        "Library/Developer/Xcode/DerivedData": 11.6, "Library/Developer/Xcode/iOS DeviceSupport": 5.2,
        "Library/Developer/Xcode/Archives": 1.8, "Library/Developer/CoreSimulator/Caches": 2.4,
        "Downloads/ubuntu-24.04.iso": 6.1,
        "dev/oyun/node_modules": 1.2, "dev/web/node_modules": 2.1, "dev/api/target": 3.4, "dev/ml/.venv": 2.8,
    ]) { a, _ in a }
}

private struct Listed: Rule {
    let findings: [Finding]
    func scan(_ context: RuleContext) -> [Finding] { findings }
}

/// Metinler gerçek kurallardan gelir: küçük dosyalı bir klasör taranır, yalnızca yer ve boyut değiştirilir.
private func sampleFindings(home: URL) async throws -> [Finding] {
    let t = try TempDir(); defer { t.remove() }
    let days = ["dev/oyun/node_modules": 90, "dev/web/node_modules": 3, "dev/api/target": 45, "dev/ml/.venv": 120, "Downloads/ubuntu-24.04.iso": 200]
    for f in ["dev/oyun/package.json", "dev/web/package.json", "dev/api/pom.xml", "dev/ml/requirements.txt", "dev/ml/.venv/pyvenv.cfg"] { try t.file(f) }
    for rel in SiteTree.found.keys { try t.file(rel.hasSuffix(".iso") ? rel : rel + "/a.bin", bytes: 8_192) }
    for (rel, d) in days { try t.setModified(rel, daysAgo: d) }
    let context = RuleContext(home: t.url, scanRoots: [t.url.appendingPathComponent("dev", isDirectory: true)])
    let real = await RuleEngine.standard().scan(context, gate: SafetyGate(home: t.url))
    // Bazı kurallar yolu /private ile döndürür; ev klasörünün adından sonrası alınır.
    let relative = { (f: Finding) -> String in f.url.path.components(separatedBy: t.url.lastPathComponent + "/").last ?? "" }
    let missing = Set(SiteTree.found.keys).subtracting(real.map(relative))
    #expect(missing.isEmpty, "kurallar bulamadı: \(missing)")
    return real.compactMap { f in
        let rel = relative(f)
        guard let size = SiteTree.found[rel] else { return nil }
        return Finding(url: home.appendingPathComponent(rel), size: gb(size), category: f.category, confidence: f.confidence, reason: f.reason,
                       lastModified: f.lastModified, impact: f.impact, ruleConfidence: f.ruleConfidence, caution: f.caution,
                       fileCount: f.fileCount, newest: f.newest)
    }
}

/// Alanı gerçekten ayrılmış ama yazılmamış dosya; onay ekranı açılacak alanı diskten ölçer.
private func reserve(_ url: URL, _ size: Double) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let fd = open(url.path, O_CREAT | O_RDWR, 0o644)
    guard fd >= 0 else { return }
    defer { close(fd) }
    var store = fstore_t(fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0, fst_length: off_t(gb(size)), fst_bytesalloc: 0)
    let ok = fcntl(fd, F_PREALLOCATE, &store)
    ftruncate(fd, off_t(gb(size)))
    print("ayrılan \(url.lastPathComponent): \(ok), \(DirectorySizer.size(of: url))")
}

@MainActor private func scrollViews(_ v: NSView) -> [NSScrollView] {
    (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrollViews)
}

@MainActor private func shoot(_ view: some View, _ name: String, size: CGSize? = nil, dark: Bool, toEnd: Bool = false) async throws {
    let host = NSHostingView(rootView: view.frame(width: size?.width, height: size?.height).environment(\.displayScale, 2))
    let size = size ?? host.fittingSize
    host.frame = CGRect(origin: .zero, size: size)
    let window = RetinaWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    window.orderFrontRegardless()
    host.layoutSubtreeIfNeeded()
    // Görünümlerin kendi görevleri (disk, açılacak alan) bitsin.
    try await Task.sleep(for: .seconds(1.5))
    if toEnd {
        for s in scrollViews(host) {
            guard let doc = s.documentView else { continue }
            let y = doc.isFlipped ? max(0, doc.frame.height - s.contentView.bounds.height) : 0
            s.contentView.scroll(to: NSPoint(x: 0, y: y)); s.reflectScrolledClipView(s.contentView)
        }
        try await Task.sleep(for: .seconds(0.5))
    }
    host.layoutSubtreeIfNeeded()
    let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    let file = URL(fileURLWithPath: try #require(output)).appendingPathComponent(name + (dark ? "-dark" : "-light") + ".jpg")
    try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])?.write(to: file)
    try probe(host, window, file.deletingPathExtension().path)
    window.orderOut(nil)
    window.contentView = nil
}

/// GEÇİCİ: kapsül kenarlarındaki çizim izine karşı başka yolları dener.
@MainActor private func probe(_ host: NSView, _ window: NSWindow, _ base: String) throws {
    guard base.hasSuffix("confirm-light") || base.hasSuffix("overview-light") else { return }
    try host.dataWithPDF(inside: host.bounds).write(to: URL(fileURLWithPath: base + "-pdf.pdf"))
    let w = Int(host.bounds.width * 2), h = Int(host.bounds.height * 2)
    for flipped in [false, true] {
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let layer = host.layer else { return }
        if flipped { c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 2, y: -2) } else { c.scaleBy(x: 2, y: 2) }
        if flipped { (layer.presentation() ?? layer).render(in: c) } else { layer.render(in: c) }
        if let i = c.makeImage() {
            try NSBitmapImageRep(cgImage: i).representation(using: .jpeg, properties: [.compressionFactor: 0.9])?
                .write(to: URL(fileURLWithPath: base + "-layer\(flipped ? 2 : 1).jpg"))
        }
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-o", "-t", "jpg", "-l", "\(window.windowNumber)", base + "-screen.jpg"]
    try p.run(); p.waitUntilExit()
}

@MainActor @Test(.enabled(if: output != nil && fakeHome != nil)) func sitePictures() async throws {
    let home = FileManager.default.homeDirectoryForCurrentUser
    // Sahte ev klasörü geçerli değilse hiçbir şey yazılmaz.
    try #require(home.standardizedFileURL.path == URL(fileURLWithPath: try #require(fakeHome)).standardizedFileURL.path)
    #expect((home.path + "/dev" as NSString).abbreviatingWithTildeInPath == "~/dev")
    try FileManager.default.createDirectory(atPath: try #require(output), withIntermediateDirectories: true)
    _ = NSApplication.shared

    let t = try TempDir(); defer { t.remove() }
    let engine = RuleEngine(rules: [Listed(findings: try await sampleFindings(home: home))])
    func model() async -> ScanViewModel {
        let m = ScanViewModel(store: SettingsStore(fileURL: t.url.appendingPathComponent(UUID().uuidString + "/s.json")),
                              secrets: InMemorySecretStore(), engine: engine, scanner: SiteTree(), home: home, trasher: StubTrasher(),
                              http: StubHTTP(json: "{}"), openApps: { [] },
                              readDisk: { DiskUsage(total: gb(245.1), free: gb(38.6), purgeable: gb(8.4)) })
        await m.refreshDisk(); await m.scan(); await m.files.scan()
        return m
    }
    let size = CGSize(width: 1120, height: 840)
    let path = { (rel: String) in home.path + "/" + rel }
    try reserve(home.appendingPathComponent("Documents/film/tatil-2024.mov"), 6.1)
    try reserve(home.appendingPathComponent("Documents/film/doğum-günü.mov"), 3.3)
    try reserve(home.appendingPathComponent("Downloads/veri-seti/a.bin"), 4.2)
    try reserve(home.appendingPathComponent("dev/oyun/a.bin"), 9.8)

    try reserve(home.appendingPathComponent("Documents/sunumlar/a.bin"), 1.9)

    let apps = AppsMonitor()
    apps.refresh()
    for dark in [false, true] {
        let m = await model()
        let root = { (f: SidebarFilter) in RootView(filter: f).environment(m).environment(apps) }
        // Dar pencerede disk çubuğunun açıklamaları kısalıyor.
        try await shoot(root(.all), "overview", size: CGSize(width: 1280, height: 960), dark: dark)
        try await shoot(root(.category(.devArtifact)), "developer", size: size, dark: dark)
        m.files.toggle(try #require(m.files.tree?.node(at: path("Documents/film"))))
        let documents = HStack(spacing: 0) {
            SidebarView(filter: .constant(.folder(.documents)), hasFDA: true)
            FilesPage(folder: .documents, hasFDA: true, askAI: { _ in }, banners: { EmptyView() }, expanded: [path("Documents/film")])
                .background(Theme.canvas)
        }
        try await shoot(documents.environment(m).environment(apps), "documents", size: size, dark: dark)
        m.files.clearSelection(in: nil)
        try await shoot(root(.large), "large-items", size: size, dark: dark)
        for p in ["Documents/film", "Downloads/veri-seti", "Documents/sunumlar", "dev/oyun"] { m.files.toggle(try #require(m.files.tree?.node(at: path(p)))) }
        try await shoot(ConfirmSheet(items: m.chosen(in: .files(nil))).environment(m), "confirm", dark: dark)
        let asked = try #require(m.findings.first { $0.id == path("dev/web/node_modules") })
        try await shoot(AIPreviewSheet(prompt: AIPrompt(findings: [asked], home: home)).environment(m), "ai-preview", dark: dark, toEnd: true)
    }
}
