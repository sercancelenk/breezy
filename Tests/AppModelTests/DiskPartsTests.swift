import Testing
import DiskMonitor
@testable import AppModel

private let disk = DiskUsage(total: 1_000, free: 150, purgeable: 50)   // kullanılan 800

private func bytes(_ parts: [DiskPart]) -> [DiskPart.Kind: Int64] {
    Dictionary(uniqueKeysWithValues: parts.map { ($0.kind, $0.bytes) })
}

@Test func measuredDiskSplitsIntoPartsThatAddUp() {
    let p = DiskPart.split(disk, safe: .init(100), cleanable: .init(250), home: .init(600), trash: .init(20))
    #expect(p.map(\.kind) == [.system, .files, .trash, .decide, .safe, .purgeable, .free])
    #expect(bytes(p) == [.system: 180, .files: 350, .trash: 20, .decide: 150, .safe: 100, .purgeable: 50, .free: 150])
}

/// Ölçülmeyen şey sıfır gibi gösterilmez; kullanılan alan tek parça kalır.
@Test func beforeAnyScanUsedSpaceIsOnePart() {
    #expect(bytes(DiskPart.split(disk)) == [.used: 800, .purgeable: 50, .free: 150])
    #expect(bytes(DiskPart.split(disk, safe: .init(100), cleanable: .init(250))) == [.used: 550, .decide: 150, .safe: 100, .purgeable: 50, .free: 150])
}

@Test(arguments: [
    DiskUsage(total: 1_000, free: 0), DiskUsage(total: 1_000, free: 1_000), DiskUsage(total: 1_000, free: 999),
    DiskUsage(total: 1_000, free: 1, purgeable: 999), DiskUsage(total: 0, free: 0), DiskUsage(total: 8_000_000_000_000, free: 3),
])
func partsAlwaysAddUpToTheDisk(_ disk: DiskUsage) {
    for big: Int64 in [0, 1, 700, .max / 4] {
        let p = DiskPart.split(disk, safe: .init(big), cleanable: .init(big / 2), home: .init(big), trash: .init(big))
        #expect(p.reduce(0) { $0 + $1.bytes } == disk.total)
        #expect(p.allSatisfy { $0.bytes > 0 })
    }
}

@Test func lowerBoundsAreMarked() {
    let p = DiskPart.split(disk, safe: .init(100, isAtLeast: true), cleanable: .init(250, isAtLeast: true), home: .init(600), trash: .init(20, isAtLeast: true))
    #expect(Set(p.filter(\.isAtLeast).map(\.kind)) == [.safe, .decide, .trash])
}
