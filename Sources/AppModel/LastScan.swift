import Foundation
import CleanerCore
import DiskScanner

/// Son taramanın diske yazılan özeti: ana sayfa yeniden açılınca boş gelmesin diye.
/// Yalnızca gösterilir. Bulgu, seçim ya da öneri üretmez; bir şey taşımak için her zaman yeniden taramak gerekir.
public struct LastScan: Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public let path: String
        public let bytes: Int64
        let category: FindingCategory
    }

    public struct Folder: Codable, Equatable, Sendable, Identifiable {
        public let path: String
        public let bytes: Int64
        public let isPartial: Bool
        public var id: String { path }
        public var name: String { (path as NSString).lastPathComponent }
    }

    struct CategoryRecord: Codable, Equatable, Sendable {
        let category: FindingCategory
        let date: Date
        let isPartial: Bool
    }

    /// Ev klasörünün ölçümü.
    struct Home: Codable, Equatable, Sendable {
        let date: Date
        let isPartial: Bool
        let bytes: Int64
        /// En üstteki klasörler, büyükten küçüğe.
        let folders: [Folder]
        let large: Large?
    }

    /// Büyük dosyalar sayfasının toplamı ve hangi eşikle hesaplandığı.
    struct Large: Codable, Equatable, Sendable {
        let threshold: Int64
        let count: Int
        let bytes: Int64
        let isPartial: Bool
    }

    var categories: [CategoryRecord]
    public private(set) var items: [Item]
    var home: Home?

    /// Korunan öğeler hiçbir toplama girmediği için yazılmaz. Bu açılışta taranmayan kategoriler ve ev klasörü
    /// `old` kaydından kendi tarihleriyle kalır. Hiçbir şey taranmadıysa nil.
    init?(findings: [Finding], records: [FindingCategory: ScanRecord], home: Home?, keeping old: LastScan? = nil) {
        guard !records.isEmpty || home != nil || old != nil else { return nil }
        categories = FindingCategory.allCases.compactMap { c in
            records[c].map { CategoryRecord(category: c, date: $0.date, isPartial: $0.isPartial) } ?? old?.categories.first(where: { $0.category == c })
        }
        let fresh = findings.filter { !$0.isBlocked && records[$0.category] != nil }
            .map { Item(path: $0.url.path, bytes: $0.size, category: $0.category) }
        let known = Set(fresh.map(\.path))
        items = fresh + (old?.items ?? []).filter { records[$0.category] == nil && !known.contains($0.path) }
        self.home = home ?? old?.home
    }

    /// Taşınanlar kayıttan düşer; içinden bir şey taşınan öğe ve klasörler küçülür.
    func without(_ gone: [(path: String, bytes: Int64)]) -> LastScan {
        guard !gone.isEmpty else { return self }
        func lost(in path: String) -> Int64 { gone.filter { $0.path.hasPrefix(path + "/") }.reduce(0) { $0 + $1.bytes } }
        func isGone(_ path: String) -> Bool { gone.contains { path == $0.path || path.hasPrefix($0.path + "/") } }
        var out = self
        out.items = items.filter { !isGone($0.path) }
            .map { Item(path: $0.path, bytes: max(0, $0.bytes - lost(in: $0.path)), category: $0.category) }
        if let home {
            let folders = home.folders.filter { !isGone($0.path) }
                .map { Folder(path: $0.path, bytes: max(0, $0.bytes - lost(in: $0.path)), isPartial: $0.isPartial) }
            let bytes = max(folders.reduce(0) { $0 + $1.bytes }, home.bytes - gone.reduce(0) { $0 + $1.bytes })
            // Büyük dosyalar listesi tutulmaz; hangisinin taşındığı bilinmediği için toplamı artık gösterilmez.
            out.home = Home(date: home.date, isPartial: home.isPartial, bytes: bytes, folders: folders.sorted { $0.bytes > $1.bytes },
                            large: nil)
        }
        return out
    }

    // MARK: Özetler

    /// Menüde ve ana sayfada gösterilecek özet; bu satır için güvenilir bir kayıt yoksa nil.
    public func summary(_ item: MenuItem, home path: URL, largeThreshold: Int64, now: Date = Date()) -> MenuSummary? {
        switch item {
        case .overview:
            // Bir kategori hiç taranmadıysa toplam eksik kalır; eksik toplam gösterilmez.
            let wanted = FindingCategory.allCases.filter(\.isCleanable)
            let found = categories.filter { $0.category.isCleanable }
            guard found.count == wanted.count, let oldest = found.map(\.date).min() else { return nil }
            return summary(items.filter { $0.category.isCleanable }, ScanRecord(date: oldest, isPartial: found.contains(where: \.isPartial)), now)
        case .category(let c):
            guard let r = categories.first(where: { $0.category == c }) else { return nil }
            return summary(items.filter { $0.category == c }, ScanRecord(date: r.date, isPartial: r.isPartial), now)
        case .folder(let f):
            guard let home, let folder = home.folders.first(where: { $0.path == path.path + "/" + f.rawValue }) else { return nil }
            return MenuSummary(record: ScanRecord(date: home.date, isPartial: folder.isPartial), bytes: folder.bytes, count: 0,
                               isEmpty: folder.bytes == 0, isScanning: false, isSaved: true, now: now)
        case .large:
            guard let home, let large = home.large, large.threshold == largeThreshold else { return nil }
            return MenuSummary(record: ScanRecord(date: home.date, isPartial: large.isPartial), bytes: large.bytes,
                               count: large.count, isScanning: false, isSaved: true, now: now)
        }
    }

    private func summary(_ items: [Item], _ record: ScanRecord, _ now: Date) -> MenuSummary {
        MenuSummary(record: record, bytes: items.reduce(0) { $0 + $1.bytes }, count: items.count, isScanning: false, isSaved: true,
                    now: now)
    }

    public var folders: [Folder] { home?.folders ?? [] }
    public var homeAmount: DiskPart.Amount? { home.map { DiskPart.Amount($0.bytes, isAtLeast: $0.isPartial) } }

    // MARK: Doğrulama

    /// Bozuk ya da elle değiştirilmiş kayıt yanlış sayı göstereceğine hiç gösterilmez.
    func isTrustworthy(home root: URL, now: Date) -> Bool {
        // Kurallar aynı klasörü bağlantısı çözülmüş yoluyla da verebilir.
        let real = realpath(root.path, nil).map { p in defer { free(p) }; return String(cString: p) }
        let roots = [root.path, real ?? root.path].map { $0 + "/" }
        /// Saat geriye alınmış olabilir; küçük kaymalar sayılmaz.
        let isPast = { (d: Date) in d.timeIntervalSinceReferenceDate > 0 && d <= now.addingTimeInterval(60) }
        let isInHome = { (p: String) in roots.contains(where: p.hasPrefix) && !p.split(separator: "/").contains("..") }
        guard !categories.isEmpty || home != nil,
              Set(categories.map(\.category)).count == categories.count, categories.allSatisfy({ isPast($0.date) }),
              Set(items.map(\.path)).count == items.count,
              items.allSatisfy({ i in isInHome(i.path) && categories.contains { $0.category == i.category } }),
              Self.sum(items.map(\.bytes)) != nil else { return false }
        guard let home else { return true }
        if let large = home.large, large.threshold <= 0 || large.count < 0 || large.bytes < 0 || large.bytes > home.bytes { return false }
        guard isPast(home.date), (0...Self.largest).contains(home.bytes), Set(home.folders.map(\.path)).count == home.folders.count,
              home.folders.allSatisfy({ isInHome($0.path) }), let total = Self.sum(home.folders.map(\.bytes)) else { return false }
        return total <= home.bytes
    }

    /// Hiçbir Mac'te bu kadar yer yok; sınır, sonradan yapılan toplamların taşmasını da önler.
    private static let largest: Int64 = 1 << 50

    /// Eksi ya da olamayacak kadar büyük bir sayı varsa nil.
    private static func sum(_ values: [Int64]) -> Int64? {
        var total: Int64 = 0
        for v in values {
            guard (0...largest).contains(v), total <= largest - v else { return nil }
            total += v
        }
        return total
    }
}

extension LastScan.Home {
    init(tree: FolderNode, date: Date, large: [FolderNode], largeThreshold: Int64, isLargePartial: Bool) {
        self.init(date: date, isPartial: tree.unreadable > 0, bytes: tree.bytes,
                  folders: Self.folders(of: tree),
                  large: LastScan.Large(threshold: largeThreshold, count: large.count, bytes: large.reduce(0) { $0 + $1.bytes },
                                        isPartial: isLargePartial))
    }

    static func folders(of tree: FolderNode) -> [LastScan.Folder] {
        tree.children.filter { $0.kind != .file }.sorted { $0.bytes > $1.bytes }
            .map { LastScan.Folder(path: $0.path, bytes: $0.bytes, isPartial: $0.unreadable > 0) }
    }
}

/// `last-scan.json`: yalnızca bu kullanıcı okuyabilir. Yol, boyut, tarih ve kategori tutar; dosya içeriği hiç okunmaz.
struct LastScanStore: Sendable {
    /// Biçim değişince artar; başka sürümün dosyası okunmaz, "Taranmadı" görünür.
    static let version = 1
    /// Bundan büyük bir dosyayı biz yazmış olamayız.
    static let sizeLimit = 16_000_000

    private struct Version: Decodable { let version: Int }
    private struct File: Codable {
        let version: Int
        let categories: [LastScan.CategoryRecord]
        let items: [LastScan.Item]
        let home: LastScan.Home?
    }

    let fileURL: URL
    let home: URL

    func load(now: Date = Date()) -> LastScan? {
        // Bağlantı ya da özel dosya bizim yazdığımız olamaz; izlenmez ve açılmaz.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path), attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, size <= Self.sizeLimit,
              let data = Self.read(fileURL),
              (try? JSONDecoder().decode(Version.self, from: data))?.version == Self.version,
              let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        let scan = LastScan(categories: file.categories, items: file.items, home: file.home)
        return scan.isTrustworthy(home: home, now: now) ? scan : nil
    }

    private static func read(_ fileURL: URL) -> Data? { try? Data(contentsOf: fileURL) }

    /// Önce yalnızca kullanıcının okuyabildiği geçici bir dosyaya yazar, sonra tek adımda yerine koyar.
    func save(_ scan: LastScan) throws {
        let data = try JSONEncoder().encode(File(version: Self.version, categories: scan.categories, items: scan.items, home: scan.home))
        guard data.count <= Self.sizeLimit else { throw CocoaError(.fileWriteUnknown) }
        let folder = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let draft = folder.appendingPathComponent(".\(fileURL.lastPathComponent).\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: draft.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(draft.path, fileURL.path) == 0 else {
            let code = errno
            try? FileManager.default.removeItem(at: draft)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }
}

private extension LastScan {
    init(categories: [CategoryRecord], items: [Item], home: Home?) {
        self.categories = categories; self.items = items; self.home = home
    }
}
