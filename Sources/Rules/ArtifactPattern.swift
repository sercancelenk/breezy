import Foundation
import CleanerCore
import DiskScanner

/// Bir derleme ya da kurulum klasörünün tanımı: adı, yanında ve içinde aranan izler, silmenin etkisi.
/// Karar yalnızca dosya adlarına bakar; hiçbir dosya açılmaz.
struct ArtifactPattern: Sendable {
    /// Eşleşen klasörün içindeki ve üstündeki adlar.
    struct Evidence {
        let names: Set<String>
        /// Klasörün yanından projenin köküne kadar olan klasörlerdeki dosyaları sorar.
        let isBeside: (String) -> Bool

        func has(_ any: [String]) -> Bool { any.contains(where: names.contains) }
        func only(_ known: Set<String>, or other: (String) -> Bool = { _ in false }) -> Bool {
            names.allSatisfy { known.contains($0) || other($0) }
        }
    }

    let dirName: String
    /// Yanında bunlardan biri yoksa klasör tanınmaz; boşsa yalnızca `markers` yeter.
    var manifests: [String] = []
    /// İçinde bunlardan biri yoksa klasör tanınmaz; boşsa aranmaz.
    var markers: [String] = []
    let reason: String
    let impact: Impact
    var minBytes: Int64 = 0
    /// İçindeki her şeyi o aracın ürettiği adlardan belli mi? Belli değilse öğe yalnızca elle seçilir.
    var isProven: @Sendable (Evidence) -> Bool = { _ in true }
    var doubt = "İçinde derlemenin üretmediği dosyalar olabilir; önce bir göz at."
    /// İçinde dağıtım paketi (imzalı uygulama, .dmg, .apk) olabilen klasörler.
    var mayHoldReleases = false

    /// Kendiliğinden geri gelen önbellekte 30, geri getirmek için komut isteyende 90 gün hareketsizlik aranır.
    var quietDays: Int { impact.regeneration == .automatic ? 30 : 90 }

    func matches(_ url: URL, names: Set<String>) -> Bool {
        let parent = url.deletingLastPathComponent()
        return (manifests.isEmpty || manifests.contains { FileManager.default.fileExists(atPath: parent.appendingPathComponent($0).path) })
            && (markers.isEmpty || markers.contains(where: names.contains))
    }

    private static func comesBack(_ r: Regeneration, _ note: String, risk: Risk = .low) -> Impact {
        Impact(regeneration: r, risk: risk, note: note)
    }

    static let gradle = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
    private static let python = ["requirements.txt", "pyproject.toml"]
    private static let venv = comesBack(.manual,
        "Paket sürümleri sabitlenmediyse (requirements kilidi yoksa) aynı ortam birebir geri gelmeyebilir; yeniden kurulum internet gerektirir.",
        risk: .medium)

    /// npm: docs "Hidden Lockfiles"; pnpm: modules-yaml; Yarn 1: integrity-checker; Yarn 2+: plugin-nm.
    private static let installTraces = [".package-lock.json", ".modules.yaml", ".yarn-integrity", ".yarn-state.yml"]
    private static let nodeLocks = ["package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb"]
    /// Maven'ın ve standart eklentilerinin `target` altında açtığı klasörler.
    private static let maven: Set<String> = [
        "classes", "test-classes", "generated-sources", "generated-test-sources", "maven-status", "maven-archiver",
        "surefire-reports", "failsafe-reports", "surefire", "site", "apidocs", "javadoc-bundle-options", "antrun",
        "protoc-dependencies", "protoc-plugins", "jacoco.exec", "jacoco-it.exec",
    ]
    /// Cargo Book "Build cache" ve cargo'nun kendi dosyaları.
    private static let cargo: Set<String> = ["CACHEDIR.TAG", ".rustc_info.json", ".rustdoc_fingerprint.json", ".future-incompat-report.json",
                                             ".cargo-lock", "debug", "release", "doc", "package", "tmp"]
    /// Gradle'ın java, kotlin ve raporlama eklentilerinin `build` altında açtığı klasörler. Android'in `outputs` klasörü bilerek yok:
    /// imzalı paketler ve çökme raporlarını çözen mapping dosyaları oradadır.
    private static let gradleBuild: Set<String> = [
        "classes", "generated", "intermediates", "kotlin", "kspCaches", "libs", "reports", "resources", "test-results", "tmp", "jacoco",
        "bootRunMainClassName", "resolvedMainClassName", "extracted-include-protos", "extracted-protos",
    ]

    @Sendable private static func isMavenOrCargoOutput(_ e: Evidence) -> Bool {
        if e.has(["CACHEDIR.TAG", ".rustc_info.json"]) {
            return e.only(cargo) { $0.split(separator: "-").count >= 3 }        // hedef üçlüsü: aarch64-apple-darwin
        }
        return e.has(["classes", "test-classes", "maven-status", "maven-archiver"])
            && e.only(maven) { n in [".jar", ".jar.original", ".war", ".war.original"].contains { n.hasSuffix($0) } }
    }

    static let all: [ArtifactPattern] = [
        .init(dirName: "node_modules", manifests: ["package.json"],
              reason: "npm bağımlılıkları; `npm install` ile geri gelir",
              impact: comesBack(.manual, "Geri getirmek için `npm install` gerekir; internet yoksa veya paketin sürümü yayından kalktıysa proje çalışmaz."),
              isProven: { e in e.has(installTraces) && nodeLocks.contains(where: e.isBeside) },
              doubt: "Kilit dosyası ya da kurulum izi bulamadık; aynı sürümler geri gelmeyebilir."),
        .init(dirName: "target", manifests: ["pom.xml", "Cargo.toml"],
              reason: "Maven/Cargo derleme çıktısı; yeniden üretilir",
              impact: comesBack(.manual, "Bir sonraki `mvn package` / `cargo build` çıktıyı yeniden üretir; ilk derleme uzun sürer."),
              isProven: isMavenOrCargoOutput, mayHoldReleases: true),
        .init(dirName: "build", manifests: gradle, reason: "Gradle derleme çıktısı; yeniden üretilir",
              impact: comesBack(.manual, "Bir sonraki Gradle derlemesi çıktıyı yeniden üretir; ilk derleme uzun sürer."),
              isProven: { e in e.has(["classes", "tmp", "intermediates", "kotlin"]) && e.only(gradleBuild) }, mayHoldReleases: true),
        // Gradle User Manual, "Project-local caches". Android Studio'nun config.properties dosyası ayardır, listede yok.
        .init(dirName: ".gradle", manifests: gradle, reason: "Gradle proje önbelleği",
              impact: comesBack(.automatic, "Gradle bir sonraki çalışmada önbelleği yeniden oluşturur."),
              isProven: { e in
                  e.only(["buildOutputCleanup", "configuration-cache", "file-system.probe", "vcs-1", "noVersion", "kotlin", "checksums"]) {
                      $0.first?.isNumber == true
                  }
              }),
        // swift package reset bu klasörü bütünüyle siler (SwiftPM ResetCommands.swift).
        .init(dirName: ".build", manifests: ["Package.swift"], markers: ["workspace-state.json", "build.db", "debug", "release"],
              reason: "Swift derleme çıktısı ve inen paketler; yeniden üretilir",
              impact: comesBack(.manual, "Bir sonraki `swift build` paketleri yeniden indirir ve her şeyi sıfırdan derler."),
              isProven: { e in e.has(["workspace-state.json"]) && (e.isBeside("Package.resolved") || !e.names.contains("checkouts")) },
              mayHoldReleases: true),
        .init(dirName: ".next", manifests: ["package.json"], markers: ["BUILD_ID", "build-manifest.json", "cache", "server", "dev"],
              reason: "Next.js derleme çıktısı; yeniden üretilir",
              impact: comesBack(.manual, "Bir sonraki `next build` ya da `next dev` yeniden üretir; o zamana kadar `next start` çalışmaz."),
              mayHoldReleases: true),
        // turborepo-config: `.turbo/config.json` takım ve sunucu ayarını tutar.
        .init(dirName: ".turbo", manifests: ["package.json", "turbo.json", "turbo.jsonc"], reason: "Turborepo önbelleği",
              impact: comesBack(.automatic, "Görevler bir sonraki çalışmada sıfırdan koşar ve önbellek yeniden dolar."),
              isProven: { e in e.only(["cache", "cookies", "daemon", "logs", "runs"]) { $0.hasSuffix(".log") } },
              doubt: "Turborepo ayarların da burada olabilir."),
        // Flutter web, denemelerde açtığın tarayıcı oturumunu `chrome-device` altında saklar (web_device.dart).
        .init(dirName: ".dart_tool", manifests: ["pubspec.yaml"], markers: ["package_config.json"],
              reason: "Dart/Flutter araçlarının çıktısı; yeniden üretilir",
              impact: comesBack(.manual, "`dart pub get` / `flutter pub get` geri getirir; internet gerekebilir."),
              isProven: { e in !e.names.contains("chrome-device") && e.isBeside("pubspec.lock") },
              doubt: "Deneme tarayıcının oturumu burada olabilir ya da kilit dosyası yok."),
        .init(dirName: "Pods", manifests: ["Podfile"], markers: ["Manifest.lock"],
              reason: "CocoaPods bağımlılıkları; `pod install` ile geri gelir",
              impact: comesBack(.manual, "Geri getirmek için `pod install` gerekir; o zamana kadar proje derlenmez."),
              isProven: { e in e.isBeside("Podfile.lock") },
              doubt: "Podfile.lock yok; aynı sürümler geri gelmeyebilir."),
        .init(dirName: "venv", manifests: python, markers: ["pyvenv.cfg"], reason: "Python sanal ortamı; yeniden kurulur", impact: venv),
        .init(dirName: ".venv", manifests: python, markers: ["pyvenv.cfg"], reason: "Python sanal ortamı; yeniden kurulur", impact: venv),
        .init(dirName: ".tox", manifests: ["tox.ini", "tox.toml", "setup.cfg", "pyproject.toml"], reason: "tox test ortamları; yeniden kurulur",
              impact: comesBack(.manual, "Bir sonraki `tox` ortamları baştan kurar; internet gerekir.", risk: .medium)),
        // PEP 3147: kaynak dosyası olmayan .pyc bu klasörden zaten yüklenmez, olan yeniden üretilir.
        .init(dirName: "__pycache__", reason: "Python bytecode önbelleği",
              impact: comesBack(.automatic, "Python çalışırken bytecode dosyalarını yeniden üretir.", risk: .minimal), minBytes: 1_000_000,
              isProven: { e in e.names.allSatisfy { $0.hasSuffix(".pyc") } }),
        tool(".pytest_cache", "pytest önbelleği", "Testler aynı çalışır; yalnızca son başarısız testlerin listesi sıfırlanır."),
        tool(".mypy_cache", "mypy önbelleği", "Bir sonraki `mypy` kontrolü baştan yapar, ilk seferde uzun sürer."),
        tool(".ruff_cache", "Ruff önbelleği", "Bir sonraki `ruff` kontrolü baştan yapar."),
    ]

    /// Aracın kendisi CACHEDIR.TAG koyarak "bu bir önbellek" der (pytest cacheprovider.py, mypy build.py, ruff cache.rs).
    private static func tool(_ dir: String, _ reason: String, _ note: String) -> ArtifactPattern {
        .init(dirName: dir, markers: ["CACHEDIR.TAG"], reason: reason, impact: comesBack(.automatic, note, risk: .minimal), minBytes: 1_000_000)
    }

    private static let byName = Dictionary(grouping: all, by: \.dirName)
    static func named(_ name: String) -> [ArtifactPattern] { byName[name] ?? [] }
    /// Proje kökünü tanımak için.
    static let allManifests = Set(all.flatMap(\.manifests)).sorted()
}
