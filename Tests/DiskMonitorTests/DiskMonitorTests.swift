import Foundation
import Testing
@testable import DiskMonitor

@Test func usageFractionAndPercent() {
    let u = DiskUsage(total: 1000, free: 250)
    #expect(u.used == 750)
    #expect(u.percent == 75)
    #expect(DiskUsage(total: 0, free: 0).percent == 0) // sıfıra bölme yok
}

@Test func warnsOnlyAtOrAboveThreshold() {
    #expect(DiskMonitor.shouldWarn(DiskUsage(total: 100, free: 31)) == false) // %69
    #expect(DiskMonitor.shouldWarn(DiskUsage(total: 100, free: 30)) == true)  // %70
    #expect(DiskMonitor.shouldWarn(DiskUsage(total: 100, free: 10), threshold: 0.95) == false)
}

@Test func messageMentionsPercent() {
    #expect(DiskMonitor.message(for: DiskUsage(total: 100, free: 16)).contains("%84"))
}

@Test func readsRealVolume() throws {
    let u = try DiskMonitor.current()
    #expect(u.total > 0 && u.free > 0 && u.used + u.free + u.purgeable == u.total)
}

/// Okunamayan değer "dolu disk" değildir.
@Test func missingValuesThrowInsteadOfReadingAsFull() throws {
    #expect(throws: DiskMonitor.Unavailable.self) { try DiskMonitor.usage(total: nil, free: 1, important: 1) }
    #expect(throws: DiskMonitor.Unavailable.self) { try DiskMonitor.usage(total: 100, free: nil, important: 50) }
    let zero = try DiskMonitor.usage(total: 100, free: 40, important: 0)
    #expect(zero.free == 40 && zero.purgeable == 0 && zero.used == 60)
}

@Test func partsAlwaysAddUpToTheTotal() throws {
    for (free, important) in [(10, 30), (30, 10), (0, 0), (100, 100), (90, 500)] as [(Int64, Int64)] {
        let u = try DiskMonitor.usage(total: 100, free: free, important: important)
        #expect(u.used + u.free + u.purgeable == 100 && u.used >= 0 && u.purgeable >= 0)
    }
}

@Test func alertFiresOncePerCrossing() {
    func u(_ used: Int64) -> DiskUsage { DiskUsage(total: 1000, free: 1000 - used) }
    var warned = false, fired: [Bool] = []
    for used in [690, 700, 750, 695, 710, 670, 705] as [Int64] {
        let d = AlertPolicy.decide(u(used), wasWarned: warned)
        warned = d.warned; fired.append(d.notify)
    }
    #expect(fired == [false, true, false, false, false, false, true])
}

@Test func agentIsRenewedWhenTheSignerOrPlaceChanges() {
    #expect(AgentRegistration.action(status: .notRegistered, registeredBy: nil, current: "a") == .register)
    #expect(AgentRegistration.action(status: .enabled, registeredBy: "a", current: "a") == .none)
    #expect(AgentRegistration.action(status: .enabled, registeredBy: "ad-hoc|/x", current: "TEAM|/x") == .renew)
    #expect(AgentRegistration.action(status: .enabled, registeredBy: nil, current: "a") == .renew)
    #expect(AgentRegistration.action(status: .requiresApproval, registeredBy: nil, current: "a") == .none)
}

private func output(_ tool: String, _ args: [String]) throws -> Data {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
    p.standardOutput = pipe
    try p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return data
}

/// `df` ve `diskutil` ile tutar. Öbür testler o sırada diske yazdığı için araç, iki ölçümün arasında çalıştırılır.
@Test func matchesDfAndDiskutil() throws {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let slack: Int64 = 500_000_000
    func bracketed(_ read: () throws -> Int64) throws -> (value: Int64, free: ClosedRange<Int64>) {
        let before = try DiskMonitor.current().free, value = try read(), after = try DiskMonitor.current().free
        return (value, min(before, after) - slack ... max(before, after) + slack)
    }
    var total: Int64 = 0
    let df = try bracketed {
        let row = String(decoding: try output("/bin/df", ["-k", home]), as: UTF8.self)
            .split(separator: "\n")[1].split(separator: " ", omittingEmptySubsequences: true)
        total = Int64(row[1])! * 1024
        return Int64(row[3])! * 1024
    }
    let measured = try DiskMonitor.current().total
    #expect(abs(total - measured) < slack)
    #expect(df.free.contains(df.value))
    let container = try bracketed {
        let info = try PropertyListSerialization.propertyList(from: try output("/usr/sbin/diskutil", ["info", "-plist", "/"]), format: nil) as? [String: Any]
        return try #require(info?["APFSContainerFree"] as? Int64)
    }
    #expect(container.free.contains(container.value))
}

/// Gerçek yaz-sil: yalnızca geçici klasörde, 300 MB.
@Test func freeSpaceFollowsARealFile() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("breezy-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: url) }
    let size: Int64 = 300_000_000
    let before = try DiskMonitor.current(at: FileManager.default.temporaryDirectory).free
    var bytes = Data(count: Int(size))
    bytes.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
    try bytes.write(to: url)
    let h = try FileHandle(forWritingTo: url); try h.synchronize(); try h.close()
    let during = try DiskMonitor.current(at: FileManager.default.temporaryDirectory).free
    #expect(before - during > size / 2)
}
