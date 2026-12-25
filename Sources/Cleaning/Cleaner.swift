import Foundation
import CleanerCore
import Safety

public struct DryRun: Sendable, Equatable {
    public let allowed: [Finding]
    public let rejected: [Finding]
    public var needsSyncConsent: Bool { allowed.contains(where: \.isSynced) }
    public var totalBytes: Int64 { allowed.reduce(0) { $0 + $1.size } }
}

public struct CleanReport: Sendable {
    public struct Failure: Sendable {
        public let finding: Finding
        public let message: String
    }

    public let trashed: [Finding]
    public let failures: [Failure]
    public var reclaimedBytes: Int64 { trashed.reduce(0) { $0 + $1.size } }
}

public struct Cleaner: Sendable {
    private let gate: SafetyGate
    private let trasher: any Trasher

    public init(gate: SafetyGate, trasher: any Trasher = WorkspaceTrasher()) {
        self.gate = gate
        self.trasher = trasher
    }

    public func preview(_ findings: [Finding]) -> DryRun {
        var allowed: [Finding] = [], rejected: [Finding] = []
        for var f in findings {
            guard let denial = gate.denial(for: f.url) else { allowed.append(f); continue }
            f.blockReason = denial.message
            rejected.append(f)
        }
        return DryRun(allowed: allowed, rejected: rejected)
    }

    public func clean(_ findings: [Finding], includingSynced: Bool = false) async -> CleanReport {
        var trashed: [Finding] = []
        var failures: [CleanReport.Failure] = []
        for f in findings {
            if let denial = gate.denial(for: f.url) {
                failures.append(.init(finding: f, message: denial.message))
                continue
            }
            if f.isSynced, !includingSynced {
                failures.append(.init(finding: f, message: "iCloud ile eşitleniyor; ayrı onay vermediğin için bırakıldı."))
                continue
            }
            do {
                try await trasher.trash(f.url)
                trashed.append(f)
            } catch {
                failures.append(.init(finding: f, message: error.localizedDescription))
            }
        }
        return CleanReport(trashed: trashed, failures: failures)
    }
}
