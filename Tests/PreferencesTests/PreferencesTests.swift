import Foundation
import Testing
import TestSupport
@testable import Preferences

@Test func settingsRoundTripAndFallbacks() throws {
    let t = try TempDir(); defer { t.remove() }
    let store = SettingsStore(fileURL: t.url.appendingPathComponent("sub/settings.json"))
    #expect(store.load(home: t.url).aiEnabled == false) // dosya yok → varsayılan
    var data = SettingsData(scanRoots: ["/x"])
    let p = ProviderProfile.custom()
    data.profiles = [p]; data.activeProfileID = p.id; data.aiEnabled = true
    try store.save(data)
    #expect(store.load(home: t.url) == data)
    #expect(store.load(home: t.url).activeProfile?.id == p.id)
    try Data("garbage".utf8).write(to: store.fileURL)
    #expect(store.load(home: t.url).profiles.isEmpty) // bozuk dosya → varsayılan
}

@Test func defaultsKeepOnlyExistingRoots() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.dir("development"); try t.dir("Documents")
    let roots = SettingsData.defaults(home: t.url).scanRoots.map { URL(fileURLWithPath: $0).lastPathComponent }
    #expect(Set(roots) == ["development", "Documents"])
}

@Test func headersTextParsesAndFormats() {
    var p = ProviderProfile.openAICompatible()
    p.extraHeadersText = "X-Team: core \n bad line\nX-Env:prod: eu\n:novalue"
    #expect(p.extraHeaders == ["X-Team": "core", "X-Env": "prod: eu"])
    #expect(p.extraHeadersText == "X-Env: prod: eu\nX-Team: core")
}

@Test func inMemorySecretStore() throws {
    let s = InMemorySecretStore(); let id = UUID()
    #expect(s.secret(for: id) == nil)
    try s.setSecret("k", for: id); #expect(s.secret(for: id) == "k")
    try s.setSecret(nil, for: id); #expect(s.secret(for: id) == nil)
}

@Test func oldSettingsFileWithoutLargeThresholdStillLoads() throws {
    let t = try TempDir(); defer { t.remove() }
    let file = t.url.appendingPathComponent("s.json")
    try Data(#"{"profiles":[],"aiEnabled":true,"scanRoots":["/x"],"excludedPaths":[]}"#.utf8).write(to: file)
    let loaded = SettingsStore(fileURL: file).load(home: t.url)
    #expect(loaded.aiEnabled && loaded.scanRoots == ["/x"] && loaded.largeItemThresholdMB == 1024 && loaded.appearance == .system)
}

@Test func extraHeadersNeverStoreCredentials() {
    var p = ProviderProfile.custom()
    p.extraHeadersText = "X-Team: a\nAuthorization: Bearer sk-123\nx-api-key: k\nProxy-Authorization: z\nApi-Key: q"
    #expect(p.extraHeaders == ["X-Team": "a"])
}

@Test func appearanceChoiceRoundTrips() throws {
    let t = try TempDir(); defer { t.remove() }
    let store = SettingsStore(fileURL: t.url.appendingPathComponent("s.json"))
    var data = SettingsData()
    #expect(data.appearance == .system)
    data.appearance = .dark
    try store.save(data)
    #expect(store.load(home: t.url).appearance == .dark)
}

/// `Projects` ve `projects` aynı klasörü gösterir; kök bir kez ve diskteki adıyla eklenir.
@Test func defaultRootsListEachFolderOnceWithItsRealName() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.dir("projects")
    let roots = SettingsData.defaults(home: t.url).scanRoots.map { URL(fileURLWithPath: $0).lastPathComponent }
    #expect(roots == ["projects"])
}

/// Eski sürümün listesine dokunmamış kullanıcı yeni kökleri alır; kendi listesini kurmuş olan almaz.
@Test func newDefaultRootsReachOnlyUntouchedLists() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.dir("Projects"); try t.dir("Documents"); try t.dir("IdeaProjects")
    let file = t.url.appendingPathComponent("s.json"), store = SettingsStore(fileURL: file)
    func roots(_ saved: [String]) throws -> [String] {
        let list = saved.map { "\"" + t.url.appendingPathComponent($0).path + "\"" }.joined(separator: ",")
        try Data(#"{"profiles":[],"scanRoots":[\#(list)],"excludedPaths":["/keep"]}"#.utf8).write(to: file)
        let loaded = store.load(home: t.url)
        #expect(loaded.excludedPaths == ["/keep"])
        return loaded.scanRoots.map { URL(fileURLWithPath: $0).lastPathComponent }
    }
    #expect(try Set(roots(["Projects", "Documents"])) == ["Projects", "Documents", "IdeaProjects"])
    // Sonradan açılan klasör, eklenen kökleri düşürmez.
    try t.dir("dev")
    #expect(Set(store.load(home: t.url).scanRoots.map { URL(fileURLWithPath: $0).lastPathComponent }) == ["Projects", "Documents", "IdeaProjects"])
    #expect(try roots(["Projects"]) == ["Projects"])
    // Yeni sürümde çıkarılan kök geri gelmez.
    var mine = store.load(home: t.url)
    mine.scanRoots = [t.url.appendingPathComponent("Projects").path, t.url.appendingPathComponent("Documents").path]
    try store.save(mine)
    #expect(store.load(home: t.url).scanRoots == mine.scanRoots)
}

/// Tek bir bozuk alan hariç listesini götürmez; bozuk dosyanın yedeği kalır.
@Test func damagedSettingsKeepExclusionsAndAreBackedUp() throws {
    let t = try TempDir(); defer { t.remove() }
    let file = t.url.appendingPathComponent("s.json")
    let raw = #"{"profiles":[{"kind":"yeni"}],"scanRoots":["/x"],"excludedPaths":["/keep"],"appearance":"mor"}"#
    try Data(raw.utf8).write(to: file)
    let store = SettingsStore(fileURL: file)
    let loaded = store.load(home: t.url)
    #expect(loaded.excludedPaths == ["/keep"] && loaded.scanRoots == ["/x"])
    try store.save(loaded)
    let backups = try FileManager.default.contentsOfDirectory(atPath: t.url.path).filter { $0.contains("bozuk") }
    #expect(backups.count == 1)
    #expect(try backups.first.map { try String(contentsOf: t.url.appendingPathComponent($0), encoding: .utf8) } == raw)
}

/// Hiçbir hasar uygulamayı çökertmez; hariç listesinin eksik kaldığı bilinir ve dosya yedeklenir.
@Test(arguments: [
    (#"{"profiles":[null],"excludedPaths":["/keep"]}"#, ["/keep"], true),
    (#"{"profiles":["x",1],"excludedPaths":["/keep",null]}"#, ["/keep"], false),
    (#"{"excludedPaths":"/keep","appearance":1}"#, [], false),
    (#"{"excludedPaths":["/ke"#, [], false),
    ("[]", [], false),
])
func everyKindOfDamageIsReportedHonestly(raw: String, excluded: [String], intact: Bool) throws {
    let t = try TempDir(); defer { t.remove() }
    let file = t.url.appendingPathComponent("s.json")
    try Data(raw.utf8).write(to: file)
    let out = SettingsStore(fileURL: file).loadReportingDamage(home: t.url)
    #expect(out.settings.excludedPaths == excluded)
    let damage = try #require(out.damage)
    #expect(damage.exclusionsIntact == intact)
    #expect(try Data(contentsOf: try #require(damage.backup)) == Data(raw.utf8))
}

@Test func unreadableSettingsFileIsDamageNotAFreshStart() throws {
    let t = try TempDir(); defer { t.remove() }
    let file = try t.dir("s.json")   // dosya yerine klasör: okunamaz
    let out = SettingsStore(fileURL: file).loadReportingDamage(home: t.url)
    #expect(out.damage == .init(backup: nil, exclusionsIntact: false))
}
