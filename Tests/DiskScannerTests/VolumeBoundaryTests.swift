import Foundation
import Testing
import TestSupport
import Safety
@testable import DiskScanner

private func hdiutil(_ args: [String]) throws -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try p.run(); p.waitUntilExit()
    return p.terminationStatus
}

/// Klasörün içine bağlanmış başka bir disk (ör. ~/OrbStack) sayılmaz.
@Test func sizingStopsAtAnotherVolume() throws {
    let t = try TempDir(); defer { t.remove() }
    let image = t.url.appendingPathComponent("v.dmg"), mount = try t.dir("d/mnt")
    try #require(try hdiutil(["create", "-size", "10m", "-fs", "APFS", "-volname", "BreezyTest", image.path]) == 0)
    try #require(try hdiutil(["attach", image.path, "-mountpoint", mount.path, "-nobrowse"]) == 0)
    defer { _ = try? hdiutil(["detach", mount.path, "-force"]) }
    try Data(count: 1_000_000).write(to: mount.appendingPathComponent("other.bin"))
    try t.file("d/mine.bin", bytes: 20_000)
    #expect(DirectorySizer.size(of: t.url.appendingPathComponent("d")) < 500_000)
    #expect(DirectorySizer.measure(t.url.appendingPathComponent("d")).mounts == 1)
    let tree = HomeScanner(floor: 0).scan(home: t.url)
    #expect(tree?.node(at: t.url.path + "/d")?.mounts == 1 && (tree?.bytes ?? .max) < 60_000_000)
    #expect(SafetyGate(home: t.url).denial(for: mount.appendingPathComponent("other.bin")) == .otherVolume)
}
