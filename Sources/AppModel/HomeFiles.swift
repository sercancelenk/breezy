import Foundation
import Observation
import CleanerCore
import DiskScanner
import Safety

/// Menüde kendi satırı olan kişisel klasörler.
public enum UserFolder: String, CaseIterable, Hashable, Sendable {
    case documents = "Documents", desktop = "Desktop", downloads = "Downloads"

    public var title: String {
        switch self {
        case .documents: "Belgeler"
        case .desktop: "Masaüstü"
        case .downloads: "İndirilenler"
        }
    }

    /// Bu kadar gündür değişmemiş öğeler ayrı listelenir.
    public var oldAfterDays: Int { self == .downloads ? 90 : 365 }
}

/// Ağacın ekrandaki bir satırı.
public struct FileRow: Identifiable, Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        case node(FolderNode)
        /// Tek tek listelenmeyecek kadar küçük olanların toplamı; satırlar böylece klasörün boyutunu tutar.
        case rest(count: Int, bytes: Int64)
    }

    public let id: String
    public let depth: Int
    public let content: Content
}

/// Ev klasörünün ağacı, seçimi ve taraması. Hiçbir öğe kendiliğinden seçili gelmez.
@MainActor @Observable
public final class HomeFiles {
    public private(set) var tree: FolderNode? { didSet { version += 1 } }
    /// Ağaç her değiştiğinde artar; türetilen listeler bununla önbelleklenir.
    @ObservationIgnored private(set) var version = 0
    public private(set) var isScanning = false
    public private(set) var selection = PathSelection()
    private(set) var record: ScanRecord?
    private(set) var task: Task<Void, Never>?
    /// Bir ölçüm tamamlanınca; iptalde çağrılmaz.
    @ObservationIgnored var onFinish: (@MainActor () -> Void)?
    /// İlk taramada sonuçlar geldikçe gösterilir; boyutu henüz tamamlanmamış klasörler burada durur.
    private var unfinished: Set<String> = []
    private var opinions: [String: Finding] = [:]
    /// Taşınanlar; süren taramanın bayat sonucundan da düşülür.
    private var trashLog: [String] = []

    @ObservationIgnored private let home: URL
    @ObservationIgnored private let scanner: any TreeScanning
    @ObservationIgnored private let excluded: @MainActor () -> Set<String>
    @ObservationIgnored private let dateAdded: @Sendable (URL) -> Date?
    @ObservationIgnored private var addedDates: [String: Date?] = [:]
    /// Liste çizerken kullanılan kopya; silme anında geçit her zaman yeniden kurulur.
    @ObservationIgnored private var gate: SafetyGate
    @ObservationIgnored private var denials: [String: SafetyGate.Denial?] = [:]
    @ObservationIgnored private lazy var device = FileIdentity(of: home)?.device
    private var scanMark = 0

    init(home: URL, scanner: any TreeScanning, dateAdded: @escaping @Sendable (URL) -> Date? = DirectorySizer.dateAdded,
         excluded: @escaping @MainActor () -> Set<String>) {
        self.dateAdded = dateAdded
        self.home = home; self.scanner = scanner; self.excluded = excluded
        gate = SafetyGate(home: home)
    }

    /// En az bir tarama tamamlandı; toplamlar kesin.
    public var isMeasured: Bool { record != nil }

    // MARK: Tarama

    public func start() {
        guard !isScanning else { return }
        isScanning = true
        task = Task { await scan() }
    }

    public func cancel() { task?.cancel() }

    public func scan() async {
        isScanning = true
        defer { isScanning = false }
        let isFirst = record == nil, old = tree
        scanMark = trashLog.count
        if isFirst { tree = FolderNode(path: home.path, kind: .folder, bytes: 0, files: 0); unfinished = [home.path] }
        let flag = CancelFlag()
        let (stream, updates) = AsyncStream.makeStream(of: (FolderNode, String).self)
        let work = Task.detached { [scanner, home] in await Self.run(scanner, home, flag, updates) }
        let done = await withTaskCancellationHandler {
            for await (node, parent) in stream where isFirst { receive(node, in: parent) }
            return await work.value
        } onCancel: { flag.set() }
        unfinished = []
        guard var done, !Task.isCancelled else {
            if isFirst { tree = nil; selection = PathSelection() }
            return
        }
        let partial = tree
        for path in trashLog[scanMark...] { done = done.removing(path) ?? done }
        tree = done
        denials = [:]; addedDates = [:]
        // Aynı yola başka bir öğe geldiyse eski onay ona geçmez.
        let before = isFirst ? partial : old
        selection.keep { path in done.node(at: path).map { $0.inode == before?.node(at: path)?.inode } ?? false }
        record = ScanRecord(date: Date(), isPartial: done.unreadable > 0)
        onFinish?()
    }

    /// Gezgin iş parçacıklarını bekletir; bu yüzden eşzamanlılık havuzunun dışında çalışır.
    private nonisolated static func run(_ scanner: any TreeScanning, _ home: URL, _ flag: CancelFlag,
                                        _ updates: AsyncStream<(FolderNode, String)>.Continuation) async -> FolderNode? {
        await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async {
                let tree = scanner.scan(home: home, cancel: flag) { updates.yield(($0, $1)) }
                updates.finish()
                c.resume(returning: tree)
            }
        }
    }

    private func receive(_ node: FolderNode, in parent: String) {
        guard var root = tree else { return }
        var node = node
        for path in trashLog[scanMark...] {
            guard let rest = node.removing(path) else { return }
            node = rest
        }
        if parent == root.path {
            root.children.removeAll { $0.path == node.path }
            root.children.append(node)
            unfinished.remove(node.path)
        } else if let i = root.children.firstIndex(where: { $0.path == parent }) {
            guard unfinished.contains(parent) else { return }
            root.children[i].children.append(node)
            root.children[i].children.sort { $0.bytes > $1.bytes }
            root.children[i].bytes += node.bytes
            root.children[i].files += node.files
        } else {
            unfinished.insert(parent)
            root.children.append(FolderNode(path: parent, kind: .folder, bytes: node.bytes, files: node.files, children: [node]))
        }
        root.children.sort { $0.bytes > $1.bytes }
        root.bytes = root.children.reduce(0) { $0 + $1.bytes }
        tree = root
    }

    /// Taşınanlar ağaçtan ve seçimden düşer.
    func remove(_ items: [Finding]) {
        for f in items {
            tree = tree.flatMap { $0.removing(f.url.path, bytes: f.size) ?? $0 }
            trashLog.append(f.url.path)
        }
        let gone = items.map(\.url.path)
        selection.keep { p in !gone.contains { p == $0 || p.hasPrefix($0 + "/") } }
    }

    // MARK: Sayfalar

    public func path(of folder: UserFolder?) -> String { folder.map { home.path + "/" + $0.rawValue } ?? home.path }

    public func root(_ folder: UserFolder?) -> FolderNode? {
        folder == nil ? tree : tree?.node(at: path(of: folder))
    }

    public func isFinished(_ path: String) -> Bool { !unfinished.contains(path) }

    /// Açık klasörlerin çocukları, büyükten küçüğe. Bir klasörün altındaki satırların toplamı klasörün boyutudur.
    public func rows(_ nodes: [FolderNode], expanded: Set<String>) -> [FileRow] {
        nodes.flatMap { rows($0, depth: 0, expanded) }
    }

    public func rows(under folder: UserFolder?, expanded: Set<String>) -> [FileRow] {
        root(folder).map { children(of: $0, depth: 0, expanded) } ?? []
    }

    private func rows(_ node: FolderNode, depth: Int, _ expanded: Set<String>) -> [FileRow] {
        [FileRow(id: node.path, depth: depth, content: .node(node))]
            + (expanded.contains(node.path) ? children(of: node, depth: depth + 1, expanded) : [])
    }

    private func children(of node: FolderNode, depth: Int, _ expanded: Set<String>) -> [FileRow] {
        var out = node.children.flatMap { rows($0, depth: depth, expanded) }
        if node.restCount > 0, node.restBytes > 0 {
            out.append(FileRow(id: node.path + "/", depth: depth, content: .rest(count: node.restCount, bytes: node.restBytes)))
        }
        return out
    }

    /// Eşiği aşan dosya ve klasörler; iç içe olanlar bir kez. Bir klasörde en büyükler dışında da eşiği aşan
    /// miktar varsa klasörün kendisi listelenir. `covered`: başka bir sayfada zaten temizlenebilir olarak duranlar.
    public func biggest(atLeast threshold: Int64, covered: Set<String> = []) -> [FolderNode] {
        func visit(_ node: FolderNode) -> (found: [FolderNode], bytes: Int64) {
            if covered.contains(node.path) { return ([], node.bytes) }
            var found: [FolderNode] = [], bytes: Int64 = 0
            for c in node.children where c.bytes >= threshold {
                let r = visit(c)
                found += r.found; bytes += r.bytes
            }
            guard node.bytes - bytes >= threshold, blockReason(node) == nil else { return (found, bytes) }
            return ([node], node.bytes)
        }
        guard let tree else { return [] }
        return tree.children.filter { $0.bytes >= threshold }.flatMap { visit($0).found }.sorted { $0.bytes > $1.bytes }
    }

    /// İçindeki hiçbir şey uzun süredir değişmemiş öğeler; en üstteki klasörler. İndirilen dosya eski tarihini koruduğu için
    /// İndirilenler'de öğenin ne zaman geldiğine de bakılır.
    public func untouched(in folder: UserFolder, now: Date = Date()) -> [FolderNode] {
        let limit = now.addingTimeInterval(-Double(folder.oldAfterDays) * 86_400)
        func visit(_ node: FolderNode) -> [FolderNode] {
            guard let newest = node.newest, newest < limit, blockReason(node) == nil else { return node.children.flatMap(visit) }
            if folder == .downloads, let added = added(node), added >= limit { return [] }
            return [node]
        }
        return (root(folder)?.children ?? []).flatMap(visit).sorted { $0.bytes > $1.bytes }
    }

    private func added(_ node: FolderNode) -> Date? {
        if let known = addedDates[node.path] { return known }
        let date = dateAdded(node.url)
        addedDates[node.path] = .some(date)
        return date
    }

    // MARK: Seçim

    /// Seçilemiyorsa nedeni.
    public func blockReason(_ node: FolderNode) -> String? {
        if !isFinished(node.path) { return "Hâlâ ölçülüyor." }
        if let denial = denial(node) { return denial.message }
        if node.mounts > 0 { return "İçinde bağlı başka bir disk var; önce onu çıkar." }
        return node.unreadable > 0 ? "İçinde okuyamadığımız yerler var; ne silineceğini görmeden seçilemez." : nil
    }

    private func denial(_ node: FolderNode) -> SafetyGate.Denial? {
        let excluded = excluded()
        if gate.excludedPaths != excluded { gate = SafetyGate(home: home, excludedPaths: excluded); denials = [:] }
        if let known = denials[node.path] { return known }
        let d = gate.denial(for: node.url)
        denials[node.path] = .some(d)
        return d
    }

    public func toggle(_ node: FolderNode) {
        if selection.state(node.path) != .on, blockReason(node) != nil { return }
        selection.toggle(node.path)
    }

    /// Sayfadaki seçimi kaldırır.
    public func clearSelection(in folder: UserFolder?) {
        let root = path(of: folder)
        selection.keep { !$0.hasPrefix(root + "/") }
    }

    func selected(in folder: UserFolder?) -> [Finding] {
        let root = path(of: folder)
        return selection.paths.filter { $0.hasPrefix(root + "/") }.compactMap { tree?.node(at: $0) }
            .filter { blockReason($0) == nil }.map(finding).sorted { $0.size > $1.size }
    }

    // MARK: Bulgu

    private static let personal: Set<String> = ["Documents", "Desktop", "Downloads", "Movies", "Music", "Pictures"]
    private static let appData = ["Library/Application Support/", "Library/Containers/", "Library/Group Containers/"]

    /// Onay ekranı, silme ve AI için.
    public func finding(_ node: FolderNode) -> Finding {
        if let o = opinions[node.path], o.size == node.bytes { return o }
        let rel = String(node.path.dropFirst(home.path.count + 1))
        let isPersonal = Self.personal.contains(rel.split(separator: "/").first.map(String.init) ?? "") || node.repositories > 0
        let isAppData = Self.appData.contains { rel.hasPrefix($0) }
        let note = isAppData ? "Bir uygulamanın kendi verisi: ayarları, hesapları ve içeriği. Silinirse uygulama sıfırdan başlar."
            : isPersonal ? "Kendi dosyaların olabilir; başka yerde yedeği yoksa geri gelmez."
            : "Ne olduğunu bilmiyoruz; geri gelmeyebilir. Silmeden önce Finder'da kontrol et."
        var f = Finding(url: node.url, size: node.bytes, category: .large, confidence: .low,
                        reason: node.kind == .file ? "Büyük dosya" : "Büyük klasör", lastModified: node.newest,
                        impact: Impact(regeneration: .never, risk: isAppData ? .high : .medium, note: note,
                                       isGeneric: !isPersonal && !isAppData, userData: isPersonal || isAppData),
                        fileCount: node.files, identity: identity(node), newest: node.newest)
        f.blockReason = blockReason(node)
        return f
    }

    private func identity(_ node: FolderNode) -> FileIdentity? {
        guard node.inode != 0, let device else { return nil }
        return FileIdentity(device: device, inode: node.inode)
    }

    /// Onaydan önce söylenmesi gerekenler.
    func withWarnings(_ f: Finding, now: Date = Date()) -> Finding {
        guard let node = tree?.node(at: f.url.path) else { return f }
        var out = f
        if node.repositories > 0 { out.warnings.append(node.repositories == 1 ? "İçinde bir git deposu var." : "İçinde \(node.repositories) git deposu var.") }
        if let n = node.newest, now.timeIntervalSince(n) < 7 * 86_400 { out.warnings.append("Son 7 günde değişmiş.") }
        out.isSynced = node.cloudFiles > 0
        return out
    }

    func apply(_ change: ([Finding]) -> [Finding], to ids: [String]) {
        for f in change(ids.compactMap { tree?.node(at: $0) }.map(finding)) { opinions[f.id] = f }
    }
}
