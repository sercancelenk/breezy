import Foundation
import Testing
import TestSupport
import CleanerCore
@testable import Rules

@Test func iosBackupsAreListedAsNonRegenerableBackups() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Library/Application Support/MobileSync/Backup/uuid1/Manifest.db", bytes: 20_000)
    let out = RuleEngine.backupRule.scan(RuleContext(home: t.url))
    #expect(out.count == 1 && out[0].category == .backup)
    #expect(out[0].impact.regeneration == .never && !out[0].impact.preselectable)
}

@Test func downloadsInstallersOnlyByExtensionAndNeverPreselected() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("Downloads/app.dmg", bytes: 20_000)
    try t.file("Downloads/tool.pkg", bytes: 20_000)
    try t.file("Downloads/notes.pdf", bytes: 20_000)
    try t.file("Downloads/sub/disk.iso", bytes: 20_000)
    let old = Date().addingTimeInterval(-60 * 86_400)
    try t.setModified("Downloads/app.dmg", daysAgo: 900)
    let out = InstallersRule().scan(RuleContext(home: t.url, dateAdded: { $0.lastPathComponent == "tool.pkg" ? old : Date() }))
    #expect(Set(out.map { $0.url.lastPathComponent }) == ["app.dmg", "tool.pkg", "disk.iso"])
    #expect(out.allSatisfy { $0.category == .installers && $0.confidence != .high })
    // Yaş, dosyanın kendi tarihinden değil indirildiği günden gelir.
    #expect(Set(out.filter { $0.confidence == .medium }.map(\.url.lastPathComponent)) == ["tool.pkg"])
    #expect(out.first { $0.url.lastPathComponent == "app.dmg" }?.reason.contains("bugün eklendi") == true)
}
