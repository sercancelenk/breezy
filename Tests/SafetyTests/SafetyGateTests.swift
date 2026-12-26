import Foundation
import Testing
import TestSupport
@testable import Safety

@Test func rejectsHomeAndProtectedRoots() throws {
    let t = try TempDir(); defer { t.remove() }
    let gate = SafetyGate(home: t.url)
    #expect(!gate.isAllowed(t.url))
    for d in ["Documents", "Desktop", "Downloads", "Library", "Library/Caches", "Library/Logs",
              "Library/Application Support", ".Trash"] {
        #expect(!gate.isAllowed(t.url.appendingPathComponent(d)), "\(d)")
    }
}

@Test func allowsChildrenOfCachesAndProjectArtifacts() throws {
    let t = try TempDir(); defer { t.remove() }
    let gate = SafetyGate(home: t.url)
    #expect(gate.isAllowed(t.url.appendingPathComponent("Library/Caches/com.foo")))
    #expect(gate.isAllowed(t.url.appendingPathComponent("Documents/proj/node_modules")))
}

@Test func rejectsOutsideHomeAndProtectedSubtrees() throws {
    let t = try TempDir(); defer { t.remove() }
    let gate = SafetyGate(home: t.url)
    #expect(!gate.isAllowed(URL(fileURLWithPath: "/System/Library")))
    #expect(!gate.isAllowed(URL(fileURLWithPath: "/usr/bin")))
    #expect(!gate.isAllowed(t.url.appendingPathComponent(".ssh/id_rsa")))
    #expect(!gate.isAllowed(t.url.appendingPathComponent("Library/Keychains/login.keychain-db")))
}

@Test func rejectsSymlinkEscapeAndDotDot() throws {
    let t = try TempDir(); defer { t.remove() }
    let gate = SafetyGate(home: t.url)
    let link = t.url.appendingPathComponent("Library/Caches/evil")
    try t.dir("Library/Caches")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/usr"))
    #expect(!gate.isAllowed(link))
    let dotdot = URL(fileURLWithPath: t.url.path + "/Library/Caches/../../../../../../../../etc")
    #expect(!gate.isAllowed(dotdot))
}

/// Bulut klasörleri, depo geçmişi ve paketlerin içi tek başına silinemez.
@Test func rejectsCloudFoldersGitInternalsAndPackageInsides() throws {
    let t = try TempDir(); defer { t.remove() }
    let gate = SafetyGate(home: t.url)
    for p in ["Library/CloudStorage/GoogleDrive-x/film.mov", "dev/repo/.git", "dev/repo/.git/objects/pack/p.pack",
              "Movies/Tatil.fcpbundle/Media/a.mov", "Pictures/Photos Library.photoslibrary/originals/a.heic",
              "Library/Application Support/MobileSync/Backup/abc/Manifest.db", "Library/Containers",
              "Library/Mail/V10/x.mbox"] {
        #expect(!gate.isAllowed(t.url.appendingPathComponent(p)), "\(p)")
    }
    for p in ["dev/repo", "Movies/Tatil.fcpbundle", "Library/Application Support/MobileSync/Backup/abc"] {
        #expect(gate.isAllowed(t.url.appendingPathComponent(p)), "\(p)")
    }
}

/// Notlar ve sohbetler gibi uygulama verileri: Apple'ınki hiç, diğerleri yalnızca bütün olarak.
@Test func appDataIsNeverDeletedInPieces() throws {
    let t = try TempDir(); defer { t.remove() }
    let gate = SafetyGate(home: t.url)
    func denial(_ p: String) -> SafetyGate.Denial? { gate.denial(for: t.url.appendingPathComponent(p)) }
    #expect(denial("Library/Group Containers/group.com.apple.notes") == .protected)
    #expect(denial("Library/Containers/com.apple.Stickies/Data") == .protected)
    #expect(denial("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite") == .insideAppData)
    #expect(denial("Library/Application Support/Signal/attachments.noindex") == .insideAppData)
    #expect(denial("Library/Application Support/Signal") == nil)
}

/// Uygulama verisinden yalnızca adı bilinen önbellekler çıkarılabilir; yanlarındaki hiçbir şey.
@Test func onlyNamedCachesInsideAppDataCanBeDeleted() throws {
    let t = try TempDir(); defer { t.remove() }
    let gate = SafetyGate(home: t.url)
    func denial(_ p: String) -> SafetyGate.Denial? { gate.denial(for: t.url.appendingPathComponent(p)) }
    for p in ["Library/Application Support/Slack/Cache", "Library/Application Support/Code/CachedData", "Library/Application Support/Cursor/Code Cache",
              "Library/Containers/com.ornek.app/Data/Library/Caches/com.ornek.app"] {
        #expect(denial(p) == nil, "\(p)")
    }
    for p in ["Library/Application Support/Slack/Local Storage", "Library/Application Support/Slack/Service Worker", "Library/Application Support/Slack/CachedData",
              "Library/Application Support/Code/User", "Library/Application Support/Code/Backups", "Library/Application Support/Code/Cache/Cache_Data",
              "Library/Application Support/Signal/Cache", "Library/Containers/com.ornek.app/Data", "Library/Containers/com.ornek.app/Data/Library/Caches",
              "Library/Containers/com.ornek.app/Data/Library/Preferences/x", "Library/Containers/com.ornek.app/Data/Documents/Library/Caches",
              "Library/Containers/com.ornek.app/Data/Library/Caches/a/b", "Library/Group Containers/g/Data/Library/Caches/x"] {
        #expect(denial(p) == .insideAppData, "\(p)")
    }
    #expect(denial("Library/Containers/com.apple.Notes/Data/Library/Caches/com.apple.Notes") == .protected)
}

@Test func protectionIgnoresLetterCaseAndUnicodeForm() throws {
    let t = try TempDir(); defer { t.remove() }
    let kept = try t.dir("Özel Klasör")
    let gate = SafetyGate(home: t.url, excludedPaths: [kept.path.decomposedStringWithCanonicalMapping])
    #expect(gate.denial(for: t.url.appendingPathComponent("documents")) == .protectedRoot)
    #expect(gate.denial(for: t.url.appendingPathComponent("LIBRARY/keychains/x")) == .protected)
    #expect(gate.denial(for: t.url.appendingPathComponent("özel klasör/a".precomposedStringWithCanonicalMapping)) == .excluded)
}

@Test func exclusionsReachedThroughSymlinksCount() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("real/keep/x.bin")
    try FileManager.default.createSymbolicLink(at: t.url.appendingPathComponent("alias"),
                                               withDestinationURL: t.url.appendingPathComponent("real"))
    let gate = SafetyGate(home: t.url, excludedPaths: [t.url.appendingPathComponent("alias/keep").path])
    #expect(gate.denial(for: t.url.appendingPathComponent("real")) == .containsExcluded("keep"))
    // Korunan yerdeki bağlantı, hedefi serbest olsa da taşınmaz.
    try t.dir(".ssh")
    let link = t.url.appendingPathComponent(".ssh/link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: t.url.appendingPathComponent("real"))
    #expect(gate.denial(for: link) == .protected)
}

@Test func bareRepositoriesAreOneWhole() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("repos/ayna.git/HEAD"); try t.dir("repos/ayna.git/refs")
    try t.file("repos/ayna.git/objects/pack/p.pack")
    let gate = SafetyGate(home: t.url)
    #expect(gate.denial(for: t.url.appendingPathComponent("repos/ayna.git/objects/pack/p.pack")) == .repositoryHistory)
    #expect(gate.denial(for: t.url.appendingPathComponent("repos/ayna.git")) == nil)
}

@Test func addingExclusionsKeepsTheOldOnes() throws {
    let t = try TempDir(); defer { t.remove() }
    let a = t.url.appendingPathComponent("a"), b = t.url.appendingPathComponent("b")
    let gate = SafetyGate(home: t.url, excludedPaths: [a.path]).excluding([b.path])
    #expect(gate.denial(for: a) == .excluded && gate.denial(for: b) == .excluded)
}
