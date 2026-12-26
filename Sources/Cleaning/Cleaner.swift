import Foundation
import CleanerCore
import DiskScanner
import Safety

public struct DryRun: Sendable, Equatable {
    public let allowed: [Finding]
    public let rejected: [Finding]
    /// Uygulaması açık olduğu için şu an atlanacaklar.
    public var inUse: Set<String> = []
    public var needsSyncConsent: Bool { allowed.contains(where: \.isSynced) }
    public var totalBytes: Int64 { allowed.reduce(0) { $0 + $1.size } }

    /// Şu an onaylansa gerçekten taşınacaklar.
    public func movable(includingSynced: Bool) -> [Finding] {
        allowed.filter { !inUse.contains($0.id) && (includingSynced || !$0.isSynced) }
    }
}

public struct CleanReport: Sendable {
    public struct Failure: Sendable, Identifiable {
        public let finding: Finding
        public let message: String
        /// Öğe artık yerinde yok; listede tutulmaz.
        public var isGone = false
        public var id: String { finding.id }
    }

    public let trashed: [Finding]
    public let failures: [Failure]
    public let receipt: Receipt
    public var reclaimedBytes: Int64 { trashed.reduce(0) { $0 + $1.size } }
}

public struct Cleaner: Sendable {
    private let gate: SafetyGate
    private let trasher: any Trasher
    private let openApps: @Sendable () -> [OpenApp]

    public init(gate: SafetyGate, trasher: any Trasher = WorkspaceTrasher(),
                openApps: @escaping @Sendable () -> [OpenApp] = AppInUse.openApps) {
        self.gate = gate
        self.trasher = trasher
        self.openApps = openApps
    }

    public func preview(_ findings: [Finding]) -> DryRun {
        let apps = openApps()
        var allowed: [Finding] = [], rejected: [Finding] = [], inUse = Set<String>()
        for var f in findings {
            if let denial = gate.denial(for: f.url) {
                f.blockReason = denial.message
                rejected.append(f)
                continue
            }
            if let app = AppInUse.user(of: f, home: gate.home, among: apps) {
                f.warnings.append("\(app.name) açık. Şimdi kapatırsan taşınır, açık kalırsa atlanır.")
                inUse.insert(f.id)
            }
            allowed.append(f)
        }
        return DryRun(allowed: allowed, rejected: rejected, inUse: inUse)
    }

    /// Taramaya güvenmez: her öğe taşınmadan hemen önce yeniden sınanır, uymayan nedeniyle atlanır.
    public func clean(_ findings: [Finding], includingSynced: Bool = false) async -> CleanReport {
        var trashed: [Finding] = [], items: [Receipt.Item] = []
        var failures: [CleanReport.Failure] = []
        for f in findings {
            if let problem = problem(with: f, includingSynced) { failures.append(problem); continue }
            do {
                let place = try await trasher.trash(f.url)
                trashed.append(f)
                items.append(.init(original: f.url.path, trashed: place?.path, bytes: f.size, identity: f.identity))
            } catch {
                failures.append(.init(finding: f, message: error.localizedDescription))
            }
        }
        return CleanReport(trashed: trashed, failures: failures, receipt: Receipt(items: items))
    }

    private func problem(with f: Finding, _ includingSynced: Bool) -> CleanReport.Failure? {
        func skip(_ message: String) -> CleanReport.Failure { .init(finding: f, message: message) }
        if let denial = gate.denial(for: f.url) { return skip(denial.message) }
        if f.isSynced, !includingSynced { return skip("iCloud ile eşitleniyor; ayrı onay vermediğin için bıraktık.") }
        if let app = AppInUse.user(of: f, home: gate.home, among: openApps()) {
            return skip("\(app.name) açık; kapatıp yeniden dene.")
        }
        // Öneri projenin kullanılmamasına dayanıyordu; taramadan sonra üzerinde çalışıldıysa öneri de geçersizdir.
        if let q = f.quiet, let newest = Activity.around(q.place).newest, newest > q.since {
            return skip("Taramadan sonra kullanılmış; yeniden tarayıp bir daha bak.")
        }
        // Kendiliğinden geri gelenler sürekli değişir; kişisel, geri gelmeyen ve hareketsiz diye önerilen öğelerde yeni içerik varsa dokunulmaz.
        let mustBeSame = !f.impact.preselectable || f.quiet != nil
        let grown = mustBeSame && FileIdentity(of: f.url) == f.identity ? newContent(in: f) : nil
        // Kimlik en son bakılır: içeriği saymak uzun sürebilir.
        guard let identity = FileIdentity(of: f.url) else {
            return .init(finding: f, message: "Artık yerinde değil.", isGone: true)
        }
        guard identity == f.identity else { return skip("Taramadan sonra yerine başka bir öğe gelmiş; yeniden tara.") }
        return grown.map(skip)
    }

    private func newContent(in f: Finding) -> String? {
        let now = DirectorySizer.measure(f.url)
        if now.mounts > 0 { return "İçinde bağlı başka bir disk var; önce onu çıkar." }
        if now.unreadable > 0 { return "İçinde okuyamadığımız yerler var; ne silineceğini göremiyoruz." }
        let isNewer = f.newest.flatMap { old in now.newest.map { $0 > old } } ?? false
        // Taşınan dosya eski tarihini korur; onu sayı ele verir.
        let hasMore = f.fileCount.map { now.files > $0 } ?? false
        return isNewer || hasMore ? "Taramadan sonra değişti; yeniden tarayıp bir daha bak." : nil
    }
}
