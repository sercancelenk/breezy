import Foundation
import Observation
import CleanerCore
import DiskMonitor
import DiskScanner
import Rules
import Safety
import Preferences
import AI
import Cleaning

@MainActor @Observable
public final class ScanViewModel {
    public enum Phase: Equatable, Sendable { case idle, scanning, ready, cleaning, done }

    public private(set) var phase: Phase = .idle
    public private(set) var findings: [Finding] = []
    public var selected: Set<String> = []
    public private(set) var report: CleanReport?
    public private(set) var aiStatus: String?
    public private(set) var aiRunning = false
    /// Son AI isteği başarısızsa nedeni; başarılıysa nil.
    public private(set) var aiError: String?
    /// Belgeler, Masaüstü, İndirilenler ve büyük dosyalar aynı ağacı ve seçimi paylaşır.
    public let files: HomeFiles
    /// Tek başına yeniden taranan kategoriler; tam taramada boştur.
    public private(set) var scanningCategories: Set<FindingCategory> = []
    /// Süren taramada işi biten kategoriler.
    public private(set) var finishedCategories: Set<FindingCategory> = []
    /// Önceki açılıştan kalan özet; bu açılışta taranmayan satırlarda tarihiyle gösterilir. Seçime ve temizliğe girmez.
    private var lastScan: LastScan?
    private(set) var scanTask: Task<Void, Never>?
    private var categoryTask: Task<Void, Never>?
    /// Çöp Kutusu'na taşınan öğe kimlikleri; süren taramaların bayat sonuçlarını süzmek için.
    private var trashLog: [String] = []
    private var records: [FindingCategory: ScanRecord] = [:]
    /// nil = ölçülemedi ya da henüz ölçülmedi; "dolu" anlamına gelmez.
    public private(set) var disk: DiskUsage?
    public private(set) var trash: SizeResult?
    /// Son temizlikler, yeniden eskiye.
    public private(set) var history: [Receipt]
    /// Son temizlikte taşınanlar ve o andaki boş alan; Çöp Kutusu boşaltılınca gerçek kazancı söylemek için.
    private var awaitingEmpty: (items: [Receipt.Item], free: Int64)?
    public private(set) var gain: SpaceGain?
    public var settings: SettingsData {
        get { settingsBox.value }
        set { settingsBox.value = newValue }
    }
    private let settingsBox: SettingsBox
    /// Ayar dosyası bozuk bulunduysa; kullanıcı onaylayana kadar hiçbir öğe önerilmez.
    public private(set) var damage: SettingsStore.Damage?

    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let engine: RuleEngine
    @ObservationIgnored private let home: URL
    @ObservationIgnored private let trasher: any Trasher
    @ObservationIgnored private let http: any HTTPClient
    @ObservationIgnored private let readDisk: @Sendable () throws -> DiskUsage
    @ObservationIgnored private let isSynced: @Sendable (URL) -> Bool
    @ObservationIgnored private let openApps: @Sendable () -> [OpenApp]
    @ObservationIgnored private let dateAdded: @Sendable (URL) -> Date?
    @ObservationIgnored private let historyStore: CleanHistory
    @ObservationIgnored private let lastScanStore: LastScanStore
    @ObservationIgnored private var progressID = 0
    @ObservationIgnored private var largeCache: (key: LargeKey, nodes: [FolderNode])?

    public init(store: SettingsStore, secrets: any SecretStore, engine: RuleEngine = .standard(), scanner: any TreeScanning = HomeScanner(),
                home: URL, trasher: any Trasher = WorkspaceTrasher(),
                http: any HTTPClient = URLSessionHTTPClient(),
                isSynced: @escaping @Sendable (URL) -> Bool = { FileManager.default.isUbiquitousItem(at: $0) },
                openApps: @escaping @Sendable () -> [OpenApp] = AppInUse.openApps,
                dateAdded: @escaping @Sendable (URL) -> Date? = DirectorySizer.dateAdded,
                readDisk: (@Sendable () throws -> DiskUsage)? = nil) {
        self.openApps = openApps
        historyStore = CleanHistory(fileURL: store.fileURL.deletingLastPathComponent().appendingPathComponent("history.json"))
        history = historyStore.load()
        lastScanStore = LastScanStore(fileURL: store.fileURL.deletingLastPathComponent().appendingPathComponent("last-scan.json"), home: home)
        self.readDisk = readDisk ?? { try DiskMonitor.current(at: home) }
        self.store = store; self.secrets = secrets; self.engine = engine
        self.home = home; self.trasher = trasher; self.http = http
        let loaded = store.loadReportingDamage(home: home)
        let box = SettingsBox(loaded.settings)
        settingsBox = box
        self.isSynced = isSynced
        self.dateAdded = dateAdded
        files = HomeFiles(home: home, scanner: scanner, dateAdded: dateAdded) { Set(box.value.excludedPaths) }
        damage = loaded.damage
        if damage?.backup != nil { try? store.save(loaded.settings) }
        lastScan = lastScanStore.load()
        files.onFinish = { [weak self] in self?.rememberScan() }
    }

    public static func live() -> ScanViewModel {
        ScanViewModel(store: .standard, secrets: KeychainSecretStore(),
                      home: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// Full Disk Access yoksa Safari klasörü listelenemez (TCC reddi).
    public static func hasFullDiskAccess(home: URL) -> Bool {
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("Library/Safari").path)
            return true
        } catch {
            let ns = error as NSError
            let posix = (ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
            return !(ns.code == NSFileReadNoPermissionError || posix == Int(EPERM) || posix == Int(EACCES))
        }
    }

    // MARK: Türetilmiş durum

    /// Bir sayfanın kapsamı: sayı, boyut, seçim ve temizlik hep aynı öğelerden hesaplanır.
    /// `files(nil)`: büyük dosyalar sayfası, yani bütün ev klasörü.
    public enum Scope: Hashable, Sendable { case smart, category(FindingCategory), files(UserFolder?) }

    public var grouped: [(category: FindingCategory, items: [Finding])] {
        FindingCategory.allCases.compactMap { c in
            let items = findings(in: .category(c))
            return items.isEmpty ? nil : (category: c, items: items)
        }
    }
    public var totalBytes: Int64 { findings.reduce(0) { $0 + ($1.isBlocked ? 0 : $1.size) } }

    /// Sayfada listelenen bulgular; dosya sayfalarında liste ağaçtan gelir.
    public func findings(in scope: Scope) -> [Finding] {
        switch scope {
        case .smart: findings
        case .category(let c): findings.filter { $0.category == c }
        case .files(let folder): aiCandidates(folder)
        }
    }

    public func selectedFindings(in scope: Scope = .smart) -> [Finding] {
        if case .files(let folder) = scope { return files.selected(in: folder) }
        return findings(in: scope).filter { !$0.isBlocked && selected.contains($0.id) }
    }

    /// AI'a sorulabilecek en büyük öğeler.
    private func aiCandidates(_ folder: UserFolder?) -> [Finding] {
        (folder.map { files.root($0)?.children ?? [] } ?? largeNodes).filter { files.blockReason($0) == nil }.map(files.finding)
    }

    private struct LargeKey: Equatable { let version: Int, threshold: Int64, covered: Set<String>, excluded: [String] }

    /// Eşiği aşan dosya ve klasörler; temizlenebilir olarak zaten listelenenler burada tekrar sayılmaz.
    public var largeNodes: [FolderNode] {
        let key = LargeKey(version: files.version, threshold: largeThresholdBytes,
                           covered: Set(cleanableFindings.map(\.id)), excluded: settings.excludedPaths)
        _ = files.tree
        if let largeCache, largeCache.key == key { return largeCache.nodes }
        let nodes = files.biggest(atLeast: key.threshold, covered: key.covered)
        largeCache = (key, nodes)
        return nodes
    }

    // MARK: Disk ve menü

    /// Disk durumu ve Çöp Kutusu boyutu. Çöp Kutusu'na taşımak tek başına yer açmaz, bu yüzden ayrı gösterilir.
    public func refreshDisk() async {
        disk = try? readDisk()
        let url = home.appendingPathComponent(".Trash", isDirectory: true)
        trash = await Task.detached(priority: .utility) { DirectorySizer.measure(url) }.value
        // Boş alan ancak Çöp Kutusu gerçekten boşalınca karşılaştırılır.
        if let waiting = awaitingEmpty, let free = disk?.free, !waiting.items.contains(where: { $0.isInTrash || $0.isBack }) {
            gain = SpaceGain(before: waiting.free, after: free)
        }
    }

    public func summary(_ item: MenuItem, now: Date = Date()) -> MenuSummary {
        let live = liveSummary(item, now: now)
        guard live.state == .notScanned, let lastScan else { return live }
        return lastScan.summary(item, home: home, largeThreshold: largeThresholdBytes, now: now) ?? live
    }

    /// Birlikte taranan kategorilerin özeti.
    public func summary(of categories: [FindingCategory], now: Date = Date()) -> MenuSummary {
        total(categories, isScanning: phase == .scanning || !scanningCategories.isDisjoint(with: categories), now: now)
    }

    /// Toplam, satırların toplamıdır. Hiç taranmamış bir satır varsa toplam eksik kalır ve gösterilmez.
    private func total(_ categories: [FindingCategory], isScanning: Bool, now: Date) -> MenuSummary {
        let rows = categories.map { summary(.category($0), now: now) }, dates = rows.compactMap(\.scannedAt)
        guard dates.count == rows.count, let oldest = dates.min() else {
            return MenuSummary(record: nil, bytes: 0, count: 0, isScanning: isScanning, now: now)
        }
        return MenuSummary(record: ScanRecord(date: oldest, isPartial: rows.contains(where: \.isPartial)), bytes: rows.reduce(0) { $0 + $1.bytes },
                           count: rows.reduce(0) { $0 + $1.count }, isScanning: isScanning, isSaved: rows.contains(where: \.isSaved), now: now)
    }

    private func liveSummary(_ item: MenuItem, now: Date) -> MenuSummary {
        switch item {
        case .overview:
            return total(FindingCategory.allCases.filter(\.isCleanable), isScanning: phase == .scanning, now: now)
        case .category(let c):
            let items = findings(in: .category(c))
            // Sayı ve boyut aynı öğeleri anlatır: korunanlar listede görünür ama ikisine de girmez.
            let open = items.filter { !$0.isBlocked }
            return MenuSummary(record: records[c], bytes: open.reduce(0) { $0 + $1.size }, count: open.count, isEmpty: items.isEmpty,
                               isScanning: phase == .scanning || scanningCategories.contains(c), now: now)
        case .folder(let f):
            // İlk taramada biten klasörün sayısı diğerlerini beklemeden kesinleşir.
            let node = files.root(f), isDone = node != nil && files.isFinished(files.path(of: f))
            let date = files.record?.date ?? (isDone ? now : nil)
            return MenuSummary(record: date.map { ScanRecord(date: $0, isPartial: (node?.unreadable ?? 0) > 0) },
                               bytes: node?.bytes ?? 0, count: node?.files ?? 0,
                               isScanning: files.isScanning && !(files.record == nil && isDone), now: now)
        case .large:
            let nodes = largeNodes
            let record = files.record.map { ScanRecord(date: $0.date, isPartial: isLargePartial) }
            return MenuSummary(record: record, bytes: nodes.reduce(0) { $0 + $1.bytes }, count: nodes.count,
                               isScanning: files.isScanning, now: now)
        }
    }

    /// Gereksiz olabilecekler; kişisel dosyalar ve yedekler bu toplama girmez.
    public var cleanableFindings: [Finding] { findings.filter { $0.category.isCleanable && !$0.isBlocked } }
    public var recommendedBytes: Int64 {
        let ids = recommended(findings)
        return findings.reduce(0) { $0 + (ids.contains($1.id) ? $1.size : 0) }
    }

    /// Sayfadaki seçim: sayı ve boyut hep aynı öğelerden hesaplanır.
    public func selection(in scope: Scope) -> (count: Int, bytes: Int64) {
        let chosen = selectedFindings(in: scope)
        return (chosen.count, chosen.reduce(0) { $0 + $1.size })
    }

    /// Güvenle temizlenebilecekler: yalnızca bu açılıştaki taramadan. Kayıtlı özet hiçbir zaman öneri üretmez.
    public var recommendedFindings: [Finding] {
        let ids = recommended(findings)
        return findings.filter { ids.contains($0.id) }
    }

    /// Kararı kullanıcıya kalanlar, kategori kategori, büyükten küçüğe.
    public var undecided: [(category: FindingCategory, bytes: Int64, count: Int)] {
        let ids = recommended(findings)
        return Dictionary(grouping: cleanableFindings.filter { !ids.contains($0.id) }, by: \.category)
            .map { (category: $0.key, bytes: $0.value.reduce(0) { $0 + $1.size }, count: $0.value.count) }
            .sorted { ($0.bytes, $1.category.rawValue) > ($1.bytes, $0.category.rawValue) }
    }

    /// Diski dolduran parçalar; disk okunamadıysa boş.
    public var diskParts: [DiskPart] {
        guard let disk else { return [] }
        let all = summary(.overview), isAtLeast = all.isPartial
        let cleanable = all.scannedAt == nil ? nil : DiskPart.Amount(all.bytes, isAtLeast: isAtLeast)
        let measured = files.isMeasured ? files.tree.map { DiskPart.Amount($0.bytes, isAtLeast: $0.unreadable > 0) } : lastScan?.homeAmount
        // Kayıtlı özet neyin güvenli olduğunu söylemez; o zaman temizlenebilir alan tek parça kalır.
        let safe = cleanable == nil || all.isSaved ? nil : DiskPart.Amount(recommendedBytes, isAtLeast: isAtLeast)
        return DiskPart.split(disk, safe: safe, cleanable: cleanable, home: measured,
                              trash: trash.map { .init($0.bytes, isAtLeast: $0.unreadable > 0) })
    }

    /// Ev klasöründe en çok yer kaplayanlar ve ne zaman ölçüldükleri.
    public var topFolders: (folders: [LastScan.Folder], measuredAt: Date?) {
        guard files.isMeasured, let tree = files.tree else { return (lastScan?.folders ?? [], lastScan?.home?.date) }
        return (LastScan.Home.folders(of: tree), files.record?.date)
    }

    /// Özeti bir sonraki açılış için saklar. Yazılamazsa tarama etkilenmez, bir sonraki açılış "Taranmadı" ile başlar.
    private func rememberScan() {
        var measured: LastScan.Home?
        if files.isMeasured, let tree = files.tree, let date = files.record?.date {
            measured = LastScan.Home(tree: tree, date: date, large: largeNodes, largeThreshold: largeThresholdBytes, isLargePartial: isLargePartial)
        }
        guard let scan = LastScan(findings: findings, records: records, home: measured, keeping: lastScan) else { return }
        lastScan = scan
        try? lastScanStore.save(scan)
    }

    /// Library'nin macOS'e ait bölümleri her zaman kapalıdır; satırı yalnızca kullanıcının klasörleri kısmi yapar.
    private var isLargePartial: Bool {
        (files.tree?.unreadable ?? 0) > (files.tree?.node(at: home.path + "/Library")?.unreadable ?? 0)
    }

    private func record(_ categories: some Sequence<FindingCategory>, _ log: ScanLog) {
        let partial = log.incompleteCategories
        for c in categories { records[c] = ScanRecord(date: Date(), isPartial: partial.contains(c)) }
    }

    // MARK: Seçim

    public var settingsNotice: String? {
        guard let damage else { return nil }
        let copy = damage.backup.map { " Eskisini \($0.lastPathComponent) adıyla sakladık." } ?? " Eskisinin yedeği alınamadı."
        return damage.exclusionsIntact
            ? "Ayar dosyan bozulmuştu, okunabilen ayarları kurtardık.\(copy) Hariç tuttuğun yollar korundu."
            : "Ayar dosyan bozulmuştu ve hariç tuttuğun yolların tamamı okunamadı.\(copy) Ayarlar → Tarama'dan listeyi kontrol et; onaylayana kadar hiçbir öğe seçili gelmez."
    }

    public func acknowledgeSettingsNotice() {
        damage = nil
        saveSettings()
    }

    private func recommended(_ items: [Finding]) -> Set<String> {
        if let damage, !damage.exclusionsIntact { return [] }
        return Set(items.filter { $0.verdict == .recommended }.map(\.id))
    }

    /// "Güvenli olanları seç": yalnızca sayfadaki önerilenler. Dosya sayfalarında hiçbir şey önerilmez.
    public func selectRecommended(in scope: Scope = .smart) {
        if case .files = scope { return }
        let items = findings(in: scope)
        selected.subtract(items.map(\.id))
        selected.formUnion(recommended(items))
    }

    public func clearSelection(in scope: Scope) {
        if case .files(let folder) = scope { files.clearSelection(in: folder) } else { selected.subtract(findings(in: scope).map(\.id)) }
    }

    /// Korunan öğe seçilemez.
    public func toggle(_ finding: Finding) {
        if selected.contains(finding.id) { selected.remove(finding.id) } else if !finding.isBlocked { selected.insert(finding.id) }
    }

    /// AI bir öğeyi kötüleştirdiyse seçimden düşer; kullanıcının önceden bilerek seçtikleri kalır.
    private func dropWorsened(since before: [Finding]) {
        let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for f in findings {
            guard let o = old[f.id] else { continue }
            if o.verdict == .recommended && f.verdict != .recommended || o.impact.preselectable && !f.impact.preselectable {
                selected.remove(f.id)
            }
        }
    }

    // MARK: Akış

    public func startScan() {
        guard phase != .scanning, phase != .cleaning else { return }
        phase = .scanning
        scanTask = Task {
            await scan()
            // Temizlenebilirler hemen görünür; ev klasörünün ölçümü ardından arka planda sürer.
            if phase == .ready { files.start() }
        }
    }

    public func cancelScan() { scanTask?.cancel() }

    public func scan() async {
        guard phase != .cleaning else { return }
        phase = .scanning
        report = nil
        aiStatus = nil
        let ctx = scanContext(roots: scanRoots())
        let mark = trashLog.count
        let raw = await engine.scan(ctx, gate: gate, onFinish: progress())
        if Task.isCancelled { phase = findings.isEmpty ? .idle : .ready; return }
        let result = withoutTrashed(raw, since: mark)
        findings = result
        selected = recommended(result)
        record(FindingCategory.allCases.filter { $0 != .large }, ctx.log)
        phase = .ready
        rememberScan()
    }

    /// Güncel hariç listesiyle kurulur; taramadan sonra eklenen yol da korunur.
    private var gate: SafetyGate { SafetyGate(home: home, excludedPaths: Set(settings.excludedPaths)) }

    private func scanContext(roots: [URL]) -> RuleContext {
        RuleContext(home: home, scanRoots: roots, excludedPaths: Set(settings.excludedPaths), dateAdded: dateAdded)
    }

    /// Ev klasörü içindeki kökler; aynı klasör farklı yazımlarla eklenmişse bir kez.
    private func scanRoots() -> [URL] {
        let homeKey = PathKey(home)
        var seen = Set<DiskItemKey>()
        return settings.scanRoots.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
            .filter { PathKey($0).isInside(homeKey) && seen.insert(DiskItemKey($0)).inserted }
    }

    private func withoutTrashed(_ items: [Finding], since mark: Int) -> [Finding] {
        Self.without(trashLog[mark...].map { ($0, 0) }, items)
    }

    /// Taşınanları ve içindekileri listeden düşürür; içinden bir şey taşınan öğenin boyutunu küçültür.
    private static func without(_ gone: [(path: String, bytes: Int64)], _ items: [Finding]) -> [Finding] {
        gone.isEmpty ? items : items.compactMap { f in
            if gone.contains(where: { f.id == $0.path || f.id.hasPrefix($0.path + "/") }) { return nil }
            var f = f
            f.size = max(0, f.size - gone.filter { $0.path.hasPrefix(f.id + "/") }.reduce(0) { $0 + $1.bytes })
            return f
        }
    }

    /// Ekrandaki birimle aynı (ondalık): "1 GB" tam 1.000.000.000 bayttır. Ayar eski sürümlerle aynı sayıyı saklar.
    var largeThresholdBytes: Int64 {
        let mb = Int64(max(100, settings.largeItemThresholdMB))
        return mb >= 1024 ? mb / 1024 * 1_000_000_000 : mb * 1_000_000
    }

    public func startCategoryScan(_ c: FindingCategory) { startScan(of: [c]) }

    public func startScan(of categories: Set<FindingCategory>) {
        guard scanningCategories.isEmpty, phase != .scanning, phase != .cleaning else { return }
        scanningCategories = categories
        categoryTask = Task { await scan(categories) }
    }

    public func cancelCategoryScan() { categoryTask?.cancel() }

    public func scanCategory(_ c: FindingCategory) async { await scan([c]) }

    /// Biten kategorileri ekrana taşır; önceki taramadan geç kalan haber yok sayılır.
    private func progress() -> @Sendable (Set<FindingCategory>) -> Void {
        progressID += 1
        finishedCategories = []
        let id = progressID
        return { [weak self] done in
            Task { @MainActor [weak self] in
                guard let self, self.progressID == id else { return }
                self.finishedCategories.formUnion(done)
            }
        }
    }

    /// Yalnızca bu kategorileri yeniden tarar; diğerlerinin bulguları ve seçimleri korunur.
    public func scan(_ categories: Set<FindingCategory>) async {
        scanningCategories = categories
        defer { scanningCategories = [] }
        let ctx = scanContext(roots: scanRoots())
        let mark = trashLog.count
        let raw = await engine.scan(ctx, gate: gate, categories: categories, onFinish: progress())
        if Task.isCancelled { return }
        let result = withoutTrashed(raw, since: mark)
        let old = Set(findings.filter { categories.contains($0.category) }.map(\.id))
        let others = findings.filter { !categories.contains($0.category) }
        findings = (others + result).sorted { $0.size > $1.size }
        selected.subtract(old)
        selected.formUnion(recommended(result))
        selected.formIntersection(Set(findings.map(\.id)))
        record(categories, ctx.log)
        if phase == .idle { phase = .ready }
        rememberScan()
    }

    /// AI düğmesinin neden kapalı olduğu; kullanılabilirse nil.
    public var aiUnavailableReason: String? { aiUnavailableReason(single: false) }

    /// `single`: tek öğe sorulurken aday filtresi aranmaz.
    public func aiUnavailableReason(single: Bool, scope: Scope = .smart) -> String? {
        if settings.profiles.isEmpty { return "Tanımlı AI profili yok. Ayarlar → AI bölümünden bir profil ekleyip API key'ini gir." }
        if !settings.aiEnabled { return "AI desteği kapalı. Ayarlar → AI'dan aç ya da bağlantı testini başarıyla çalıştır." }
        if settings.activeProfile == nil { return "Aktif AI profili seçilmemiş. Ayarlar → AI → Aktif profil'den seç." }
        if single { return nil }
        if findings(in: scope).isEmpty { return "Önce bir tarama yap; AI taranan öğeleri değerlendirir." }
        if AIScorer.candidates(from: findings(in: scope)).isEmpty { return "AI'ın değerlendireceği belirsiz öğe yok; hepsi kural tarafından biliniyor. Tek bir öğe için kartındaki \"AI'a sor\"u kullanabilirsin." }
        return nil
    }

    /// Tek öğe için AI görüşü; öğe zaten yüksek güvenli olsa da sorulabilir.
    public func aiPrompt(for finding: Finding) -> AIPrompt? {
        guard aiUnavailableReason(single: true) == nil else { return nil }
        return AIPrompt(findings: [finding], home: home)
    }

    public func aiPrompt(in scope: Scope = .smart) -> AIPrompt? {
        guard settings.aiEnabled, settings.activeProfile != nil else { return nil }
        let candidates = AIScorer.candidates(from: findings(in: scope))
        return candidates.isEmpty ? nil : AIPrompt(findings: candidates, home: home)
    }

    public func runAI(_ prompt: AIPrompt) async {
        guard let profile = settings.activeProfile else { return }
        guard !aiRunning else { aiError = "Başka bir AI isteği sürüyor; bitmesini bekle."; return }
        aiRunning = true
        aiError = nil
        defer { aiRunning = false }
        let provider = ProviderFactory.make(profile: profile, apiKey: secrets.secret(for: profile.id) ?? "", http: http)
        do {
            let text = try await provider.complete(system: prompt.system, prompt: prompt.user)
            let before = findings, verdicts = try AIScorer.parse(text)
            findings = AIScorer.apply(verdicts, to: findings, prompt: prompt)
            files.apply({ AIScorer.apply(verdicts, to: $0, prompt: prompt) }, to: prompt.indexedIDs)
            dropWorsened(since: before)
            aiStatus = "AI \(prompt.indexedIDs.count) öğeyi değerlendirdi."
        } catch {
            aiError = error.localizedDescription
            aiStatus = "AI kullanılamadı, kural tabanlı sonuçlar gösteriliyor (\(error.localizedDescription))."
        }
    }

    /// AI yanıtından sonra gösterilecek öğeler.
    public func findings(for prompt: AIPrompt) -> [Finding] {
        let known = Dictionary(findings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return prompt.indexedIDs.compactMap { id in known[id] ?? files.tree?.node(at: id).map(files.finding) }
    }

    /// Onay ekranına verilecek liste. Ekran açıkken tarama bitse de kullanıcı yalnızca bu listeyi onaylar.
    public func chosen(in scope: Scope = .smart) -> [Finding] {
        var items = selectedFindings(in: scope)
        if case .files = scope { items = items.map { files.withWarnings($0) } }
        return withSyncWarnings(items)
    }

    /// Ana sayfadaki "Güvenle temizle" için onay listesi: yalnızca önerilenler. Kullanıcının seçimine dokunmaz.
    public func safeChoice() -> [Finding] { canClean ? withSyncWarnings(recommendedFindings) : [] }

    private func withSyncWarnings(_ items: [Finding]) -> [Finding] {
        items.map { f in
            var f = f
            if f.isSynced || isSynced(f.url) {
                f.isSynced = true
                f.warnings.append("iCloud ile eşitleniyor: diğer aygıtlarından da silinir.")
            }
            return f
        }
    }

    public func dryRun(_ items: [Finding]) -> DryRun {
        Cleaner(gate: gate, trasher: trasher, openApps: openApps).preview(items)
    }

    /// Tarama sürerken temizlik başlamaz: liste o sırada değişiyor olabilir.
    public var canClean: Bool { phase != .cleaning && phase != .scanning && scanningCategories.isEmpty }

    /// `includingSynced` verilmezse iCloud ile eşitlenen öğeler atlanır: onlar diğer aygıtlardan da silinir.
    public func clean(_ items: [Finding], includingSynced: Bool = false) async {
        guard canClean else { return }
        phase = .cleaning
        let r = await Cleaner(gate: gate, trasher: trasher, openApps: openApps).clean(items, includingSynced: includingSynced)
        // Geri alma kaydı her şeyden önce yazılır.
        if !r.trashed.isEmpty {
            history = Array(([r.receipt] + history).prefix(CleanHistory.limit))
            try? historyStore.save(history)
        }
        report = r
        // Bu arada kaybolmuş öğeler de listelerden düşer.
        let gone = r.trashed + r.failures.filter(\.isGone).map(\.finding)
        trashLog += gone.map(\.id)
        findings = Self.without(gone.map { ($0.id, $0.size) }, findings)
        selected.formIntersection(Set(findings.map(\.id)))
        files.remove(gone)
        lastScan = lastScan?.without(gone.map { ($0.id, $0.size) })
        rememberScan()
        phase = .done
        await refreshDisk()
        guard !r.trashed.isEmpty else { return }
        gain = nil
        let known = r.receipt.items.filter(\.isInTrash)
        awaitingEmpty = known.isEmpty ? nil : disk.map { (known, $0.free) }
    }

    /// Seçilenler Çöp Kutusu'ndan da silinince hemen açılacak alan; en az bu kadardır. İptal edilirse nil.
    public nonisolated static func reclaimable(_ items: [Finding]) async -> ReclaimEstimate? {
        let flag = CancelFlag()
        return await withTaskCancellationHandler {
            await Task.detached(priority: .utility) {
                let bytes = items.reduce(Int64(0)) { $0 + (flag.isSet ? 0 : Reclaim.atLeast($1.url, cancel: flag)) }
                return flag.isSet ? nil : ReclaimEstimate(ids: Set(items.map(\.id)), bytes: bytes)
            }.value
        } onCancel: { flag.set() }
    }

    /// Öğeyi eski yerine koyar; olmazsa nedenini döndürür. Geri konanlar bir sonraki taramada listeye döner.
    public func restore(_ item: Receipt.Item) async -> String? {
        do { try Restorer(home: home).restore(item) } catch { return error.localizedDescription }
        history = history.compactMap { r in
            var r = r
            r.items.removeAll { $0.id == item.id }
            return r.items.isEmpty ? nil : r
        }
        try? historyStore.save(history)
        awaitingEmpty?.items.removeAll { $0.id == item.id }
        if awaitingEmpty?.items.isEmpty == true { awaitingEmpty = nil }
        report = nil
        return nil
    }

    /// Geri almadan sonra sayılar yeniden ölçülür.
    public func rescanAfterRestore() async {
        await refreshDisk()
        if files.isScanning { files.cancel(); await files.task?.value }
        startScan()
    }

    public func dismissGain() { gain = nil; awaitingEmpty = nil }

    // MARK: Ayarlar

    /// Yedeği alınamamış bozuk dosyanın üzerine onaysız yazılmaz.
    public func saveSettings() {
        if let damage, damage.backup == nil { return }
        try? store.save(settings)
    }

    public func apiKey(for id: UUID) -> String { secrets.secret(for: id) ?? "" }

    /// Keychain'e yazar; başarısızlığı arayüzün gösterebilmesi için bildirir.
    @discardableResult
    public func setAPIKey(_ key: String, for id: UUID) -> Bool {
        do {
            try secrets.setSecret(key.trimmingCharacters(in: .whitespacesAndNewlines), for: id)
            return true
        } catch {
            return false
        }
    }

    public func testConnection(profile: ProviderProfile, apiKey: String) async -> String {
        let provider = ProviderFactory.make(profile: profile, apiKey: apiKey, http: http)
        do {
            let out = try await provider.complete(system: "Reply with the single word OK.", prompt: "ping")
            if settings.profiles.contains(where: { $0.id == profile.id }) {
                settings.activeProfileID = profile.id
                settings.aiEnabled = true
                saveSettings()
            }
            return "Bağlantı başarılı: \(out.prefix(40)). AI etkinleştirildi."
        } catch {
            return "Bağlantı başarısız: \(error.localizedDescription)"
        }
    }
}

/// Ölçüldüğü öğelerle birlikte durur; taşınacaklar değişince eski sayı yeni listenin yanında görünmez.
public struct ReclaimEstimate: Equatable, Sendable {
    let ids: Set<String>
    let bytes: Int64

    public func bytes(for items: [Finding]) -> Int64? { Set(items.map(\.id)) == ids ? bytes : nil }
}

/// Çöp Kutusu boşaltıldıktan sonraki gerçek fark.
public struct SpaceGain: Equatable, Sendable {
    public let before: Int64
    public let after: Int64
}

/// Ayarlar tek yerde durur; dosya ağacı silme kuralını her zaman güncel hariç listesiyle kurar.
@MainActor @Observable
private final class SettingsBox {
    var value: SettingsData
    init(_ value: SettingsData) { self.value = value }
}
