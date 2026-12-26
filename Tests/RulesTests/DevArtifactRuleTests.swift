import Foundation
import Testing
import TestSupport
import CleanerCore
@testable import Rules

private func scan(_ t: TempDir, roots: [String] = ["w"], excluded: [String] = [],
                  added: @escaping @Sendable (URL) -> Date? = { _ in nil }) -> [Finding] {
    DevArtifactRule().scan(RuleContext(home: t.url, scanRoots: roots.map { t.url.appendingPathComponent($0) },
                                       excludedPaths: Set(excluded.map { t.url.appendingPathComponent($0).path }), dateAdded: added))
}

private func name(_ f: Finding) -> String { f.url.pathComponents.suffix(2).joined(separator: "/") }
private func recommended(_ found: [Finding]) -> Set<String> { Set(found.filter { $0.verdict == .recommended }.map(name)) }

/// Kilidi ve kurulum izi olan, 200 gündür dokunulmamış bir npm projesi.
private func npm(_ t: TempDir, _ dir: String, daysAgo: Int = 200) throws {
    for f in ["package.json", "package-lock.json", "src/app.js", "node_modules/.package-lock.json"] { try t.file("\(dir)/\(f)") }
    try t.file("\(dir)/node_modules/dep/index.js", bytes: 5_000)
    try t.age(dir, daysAgo: daysAgo)
}

@Test func nodeModulesNeedsPackageJsonAndSkipsNested() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("w/p1/package.json")
    try t.file("w/p1/node_modules/dep/index.js", bytes: 5_000)
    try t.file("w/p1/node_modules/dep/node_modules/inner/i.js", bytes: 5_000)
    try t.file("w/p2/node_modules/dep/index.js", bytes: 5_000) // manifest yok
    #expect(scan(t).map(name) == ["p1/node_modules"])
}

@Test func mavenGradleAndPythonArtifacts() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("w/m/pom.xml"); try t.file("w/m/target/classes/A.class", bytes: 5_000)
    try t.file("w/g/build.gradle"); try t.file("w/g/build/out.bin", bytes: 5_000)
    try t.file("w/g/.gradle/c.bin", bytes: 5_000)
    try t.file("w/py/requirements.txt")
    try t.file("w/py/venv/pyvenv.cfg"); try t.file("w/py/venv/lib/x.py", bytes: 5_000)
    try t.file("w/py2/requirements.txt"); try t.file("w/py2/venv/notes.txt", bytes: 5_000) // pyvenv.cfg yok
    #expect(Set(scan(t).map(name)) == ["m/target", "g/build", "g/.gradle", "py/venv"])
}

@Test func symlinkNamedNodeModulesIsIgnored() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("w/p/package.json")
    try t.dir("outside/data"); try t.file("outside/data/big.bin", bytes: 5_000)
    try FileManager.default.createSymbolicLink(
        at: t.url.appendingPathComponent("w/p/node_modules"),
        withDestinationURL: t.url.appendingPathComponent("outside/data"))
    #expect(scan(t).isEmpty)
}

@Test func artifactsDeclareHowTheyComeBack() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("w/p/package.json"); try t.file("w/p/node_modules/d/i.js", bytes: 5_000)
    try t.file("w/py/requirements.txt"); try t.file("w/py/venv/pyvenv.cfg"); try t.file("w/py/venv/l.py", bytes: 5_000)
    let out = scan(t)
    let nm = try #require(out.first { $0.url.lastPathComponent == "node_modules" })
    let venv = try #require(out.first { $0.url.lastPathComponent == "venv" })
    #expect(nm.impact.regeneration == .manual && nm.impact.note.contains("npm install"))
    #expect(venv.impact.risk >= .medium)
}

// MARK: Gerçek kullanım tarihi

/// Yalnızca bütünüyle hareketsiz proje önerilir ve ekranda yalnızca bilinen şey yazar.
@Test func quietProjectIsRecommendedAndSaysOnlyWhatIsKnown() throws {
    let t = try TempDir(); defer { t.remove() }
    try npm(t, "w/eski")
    let f = try #require(scan(t).first)
    #expect(f.verdict == .recommended && f.reason.contains("projede 200 gündür değişen dosya yok"))
    #expect(f.quiet?.place.lastPathComponent == "eski")
}

/// Klasörün kendi tarihi eski kalsa da projenin herhangi bir köşesindeki yeni iş, öneriyi durdurur.
@Test(arguments: ["node_modules/dep/index.js", "src/app.js", "package.json", ".git/HEAD", ".git/index", ".git/logs/HEAD", ".idea/workspace.xml",
                  "packages/diger/src/yeni.ts", "target/x.bin"])
func anyRecentWorkInTheProjectStopsTheRecommendation(touched: String) throws {
    let t = try TempDir(); defer { t.remove() }
    for f in [".git/HEAD", ".git/index", ".git/logs/HEAD", ".idea/workspace.xml", "packages/diger/src/yeni.ts", "pom.xml", "target/x.bin"] { try t.file("w/p/\(f)") }
    try npm(t, "w/p")
    #expect(recommended(scan(t)) == ["p/node_modules"])
    try t.setModified("w/p/\(touched)", daysAgo: 3)
    let f = try #require(scan(t).first { $0.url.lastPathComponent == "node_modules" })
    #expect(f.verdict == .manual("Yakın zamanda kullanılmış: projede son değişiklik 3 gün önce.") && f.confidence == .low)
}

/// Bugün derlenen proje: `target` klasörünün kendi tarihi 90 gün önce kalmış olsa bile önerilmez.
@Test func buildThatRanTodayIsNotOld() throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("w/m/pom.xml"); try t.file("w/m/target/classes/A.class", bytes: 5_000)
    try t.age("w/m", daysAgo: 200)
    #expect(recommended(scan(t)) == ["m/target"])
    try t.file("w/m/target/classes/A.class", bytes: 6_000); try t.setModified("w/m/target/classes", daysAgo: 200)
    #expect(scan(t).first?.verdict.reason?.contains("bugün") == true)
}

@Test func middleAgeIsLeftToTheUser() throws {
    let t = try TempDir(); defer { t.remove() }
    try npm(t, "w/p", daysAgo: 45)
    let f = try #require(scan(t).first)
    #expect(f.verdict.reason?.contains("45 gün önce") == true && f.confidence == .medium)
}

/// Alt paketin bağımlılığı, deponun başka paketinde çalışılıyorsa kullanılıyor sayılır; ayrı depolar birbirini etkilemez.
@Test func activityIsMeasuredForTheWholeRepositoryOnly() throws {
    let t = try TempDir(); defer { t.remove() }
    try npm(t, "w/mono/packages/a"); try t.file("w/mono/packages/b/src/x.ts"); try t.dir("w/mono/.git")
    try npm(t, "w/ayri"); try t.dir("w/ayri/.git")
    #expect(recommended(scan(t)) == ["ayri/node_modules"])
}

/// Eski dosyalarıyla dün kopyalanmış ya da açılmış proje eski sayılmaz.
@Test func recentlyAddedProjectIsNotOld() throws {
    let t = try TempDir(); defer { t.remove() }
    try npm(t, "w/p")
    let f = try #require(scan(t, added: { _ in Date().addingTimeInterval(-2.5 * 86_400) }).first)
    #expect(f.verdict.reason?.contains("2 gün önce eklenmiş") == true)
}

@Test func unseenPartsMeanTheAgeIsUnproven() throws {
    let t = try TempDir(); defer { t.remove() }
    try npm(t, "w/p"); try t.file("w/p/gizli/x.txt"); try t.setModified("w/p/gizli/x.txt", daysAgo: 200)
    let locked = t.url.appendingPathComponent("w/p/gizli").path
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
    #expect(scan(t).first?.verdict == .manual(DevArtifactRule.ageCaution))
    // Kök, büyük bir deponun yalnızca bir parçası: gerisinde ne olduğunu görmüyoruz.
    let t2 = try TempDir(); defer { t2.remove() }
    try t2.dir("kod/depo/.git"); try npm(t2, "kod/depo/packages/a")
    #expect(scan(t2, roots: ["kod/depo/packages"]).first?.verdict == .manual(DevArtifactRule.ageCaution))
    #expect(recommended(scan(t2, roots: ["kod"])) == ["a/node_modules"])
}

/// İçine bakılmayan klasörü olan projenin yaşı kanıtlanmış sayılmaz: hariç tutulan ya da atlanan yerde çalışılmış olabilir.
@Test(arguments: ["ozel/alt/bugun.txt", "Library/src/x.swift", "dist/Uygulama.app/Contents/x"])
func skippedFoldersMakeTheAgeUnproven(file: String) throws {
    let t = try TempDir(); defer { t.remove() }
    try npm(t, "w/p"); try npm(t, "w/komsu"); try t.file("w/p/" + file)
    #expect(recommended(scan(t, excluded: ["w/p/ozel"])) == ["komsu/node_modules"])
}

// MARK: İçerik kanıtı

/// Aracın üretmediği bir şey içeren klasör, ne kadar eski olursa olsun yalnızca elle seçilir.
@Test(arguments: [
    ("pom.xml", "target", ["classes/A.class", "maven-status/x", "app-1.0.jar"], true),
    ("pom.xml", "target", ["classes/A.class", "notlarim/plan.txt"], false),
    ("pom.xml", "target", ["benim.txt"], false),
    ("Cargo.toml", "target", ["CACHEDIR.TAG", ".rustc_info.json", "release/app", "aarch64-apple-darwin/release/app"], true),
    ("Cargo.toml", "target", ["CACHEDIR.TAG", "release/bundle/macos/Uygulama.app/Contents/MacOS/x"], false),
    ("build.gradle", "build", ["classes/A.class", "libs/a.jar", "tmp/x"], true),
    ("build.gradle", "build", ["elle-yazilmis.sh"], false),
    ("build.gradle", "build", ["intermediates/x", "outputs/apk/release/app.apk"], false),
    ("build.gradle", "build", ["classes/A.class", "libs/kurulum.dmg"], false),
    ("build.gradle", ".gradle", ["8.10/fileHashes/x.bin", "buildOutputCleanup/x"], true),
    ("build.gradle", ".gradle", ["8.10/x.bin", "config.properties"], false),
    ("package.json", ".next", ["BUILD_ID", "cache/x", "server/a.js"], true),
    ("package.json", ".turbo", ["cache/x.tar.zst", "turbo-build.log"], true),
    ("package.json", ".turbo", ["cache/x.tar.zst", "config.json"], false),
    ("requirements.txt", ".venv", ["pyvenv.cfg", "lib/x.py"], false),
])
func recommendationNeedsProofOfTheContent(manifest: String, dir: String, files: [String], ok: Bool) throws {
    let t = try TempDir(); defer { t.remove() }
    try t.file("w/p/\(manifest)")
    for f in files { try t.file("w/p/\(dir)/\(f)", bytes: 5_000) }
    try t.age("w/p", daysAgo: 300)
    let out = scan(t)
    #expect(out.map { $0.url.lastPathComponent } == [dir])
    #expect((out.first?.verdict == .recommended) == ok, "\(files) \(out.first?.verdict.reason ?? "")")
}

@Test func dependenciesWithoutALockAreNotRecommended() throws {
    let t = try TempDir(); defer { t.remove() }
    try npm(t, "w/kilitli"); try npm(t, "w/kilitsiz")
    try FileManager.default.removeItem(at: t.url.appendingPathComponent("w/kilitsiz/package-lock.json"))
    for (p, lock) in [("pod", true), ("podsuz", false)] {
        try t.file("w/\(p)/Podfile"); try t.file("w/\(p)/Pods/Manifest.lock"); try t.file("w/\(p)/Pods/A/a.m", bytes: 5_000)
        if lock { try t.file("w/\(p)/Podfile.lock") }
    }
    for (p, lock) in [("swift", true), ("swiftsiz", false)] {
        try t.file("w/\(p)/Package.swift"); try t.file("w/\(p)/.build/workspace-state.json"); try t.file("w/\(p)/.build/checkouts/a/x.swift", bytes: 5_000)
        if lock { try t.file("w/\(p)/Package.resolved") }
    }
    for (p, extra) in [("dart", "version"), ("dartweb", "chrome-device/Default/Cookies")] {
        try t.file("w/\(p)/pubspec.yaml"); try t.file("w/\(p)/pubspec.lock")
        try t.file("w/\(p)/.dart_tool/package_config.json"); try t.file("w/\(p)/.dart_tool/\(extra)", bytes: 5_000)
    }
    try t.age("w", daysAgo: 200)
    let out = scan(t)
    #expect(out.count == 8)
    #expect(recommended(out) == ["kilitli/node_modules", "pod/Pods", "swift/.build", "dart/.dart_tool"])
}

/// Python önbellekleri alt paketlerde de bulunur; içinde .pyc olmayan ya da işareti olmayan klasör tanınmaz veya önerilmez.
@Test func pythonCachesAreFoundWhereverTheyAre() throws {
    let t = try TempDir(); defer { t.remove() }
    let mb = 1_100_000
    try t.file("w/p/pyproject.toml")
    try t.file("w/p/src/paket/__pycache__/a.cpython-313.pyc", bytes: mb)
    try t.file("w/p/src/karma/__pycache__/a.cpython-313.pyc", bytes: mb); try t.file("w/p/src/karma/__pycache__/not.txt")
    try t.file("w/p/src/ufak/__pycache__/a.cpython-313.pyc")
    try t.file("w/p/.mypy_cache/CACHEDIR.TAG"); try t.file("w/p/.mypy_cache/3.13/a.json", bytes: mb)
    try t.file("w/p/.ruff_cache/a.bin", bytes: mb)      // CACHEDIR.TAG yok
    try t.age("w", daysAgo: 60)
    let out = scan(t)
    #expect(Set(out.map(name)) == ["paket/__pycache__", "karma/__pycache__", "p/.mypy_cache"])
    #expect(recommended(out) == ["paket/__pycache__", "p/.mypy_cache"])
}
