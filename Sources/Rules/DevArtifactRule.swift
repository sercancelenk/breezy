import Foundation
import CleanerCore
import DiskScanner

/// Proje köklerindeki derleme çıktıları ve bağımlılıklar. Öneri, projenin bütününde uzun süredir hiçbir dosyanın
/// değişmediği kanıtlanırsa verilir; klasörün kendi tarihi tek başına bir şey söylemez.
struct DevArtifactRule: Rule {
    static let ageCaution = "Bu projeyi en son ne zaman kullandığını kesin bilmiyoruz."
    static let releaseCaution = "İçinde hazır bir uygulama ya da kurulum paketi var; yeniden derlemek aynısını vermeyebilir."
    static let skipNames: Set<String> = [".git", ".hg", ".svn", "Library", ".Trash", "Applications",
                                          ".idea", ".vscode", "site-packages"]

    var categories: Set<FindingCategory> { [.devArtifact] }

    private struct Candidate: Sendable {
        let url: URL
        let names: Set<String>
        let size: SizeResult
        let pattern: ArtifactPattern
    }

    /// Bir iş biriminin bulduğu öğeler ve onların üstündeki klasörlerde görülen son değişiklik.
    private struct Part: Sendable {
        var found: [Candidate] = []
        var activity: [String: Activity] = [:]
    }

    func scan(_ context: RuleContext) -> [Finding] {
        var units: [URL] = []
        var trees: [(root: URL, children: [(url: URL, units: [URL])])] = []
        // Bir kök altındaki iki seviyeyi ayrı iş birimi yap: tek büyük proje klasörü taramayı geciktirmesin.
        for root in context.scanRoots {
            let children = Self.folders(in: root).map { child -> (url: URL, units: [URL]) in
                let name = child.lastPathComponent
                let isLeaf = Self.isSkipped(name) || !ArtifactPattern.named(name).isEmpty
                return (child, isLeaf ? [child] : Self.folders(in: child))
            }
            trees.append((root, children))
            units += children.flatMap(\.units)
        }
        let excluded = Set(context.excludedPaths.map(PathKey.foldName))
        let parts = Parallel.map(units) { [walk($0, context, excluded, $1)] }

        var activity: [String: Activity] = [:]
        for (path, seen) in parts.flatMap(\.activity) { activity[path, default: Activity()].add(seen) }
        for tree in trees {
            var all = Activity.look(at: tree.root)
            for child in tree.children {
                if child.units != [child.url] {
                    var own = Activity.look(at: child.url)
                    for u in child.units { own.add(activity[u.path] ?? Self.unknown) }
                    activity[child.url.path] = own
                }
                all.add(activity[child.url.path] ?? Self.unknown)
            }
            activity[tree.root.path] = all
        }
        var projects = Projects(context)
        return parts.flatMap(\.found).map { finding($0, activity, &projects, context) }
    }

    private static let unknown: Activity = { var a = Activity(); a.isComplete = false; return a }()

    /// Yollar köke göre kurulur; `/var` ile `/private/var` gibi iki yazım karışmaz.
    private static func folders(in dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .map { dir.appendingPathComponent($0.lastPathComponent, isDirectory: true) }
    }

    private static func isSkipped(_ name: String) -> Bool { skipNames.contains(name) || name.hasSuffix(".app") }

    // MARK: Gezinti

    private struct Frame {
        let level: Int16
        let path: String
        var seen = Activity()
        /// Altında bulgu var; tarihi proje için gerekecek.
        var isNeeded = false
    }

    /// Boyut ve tarih aynı gezintide toplanır; ek tarama yapılmaz.
    private func walk(_ start: URL, _ context: RuleContext, _ excluded: Set<String>, _ cancel: CancelFlag) -> Part {
        var part = Part()
        var argv: [UnsafeMutablePointer<CChar>?] = [strdup(start.path), nil]
        defer { free(argv[0]) }
        // Sembolik bağlantılar FTS_SL olarak gelir ve takip edilmez.
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            part.activity[start.path] = Self.unknown
            return part
        }
        defer { fts_close(fts) }
        var total = Activity(), stack: [Frame] = []
        func note(_ seen: Activity) {
            if stack.isEmpty { total.add(seen) } else { stack[stack.count - 1].seen.add(seen) }
        }
        func close() {
            let done = stack.removeLast()
            if done.isNeeded {
                part.activity[done.path] = done.seen
                if !stack.isEmpty { stack[stack.count - 1].isNeeded = true }
            }
            note(done.seen)
        }
        var n = 0
        while let ent = fts_read(fts) {
            n += 1
            if n % 256 == 0, cancel.isSet { break }
            let level = ent.pointee.fts_level
            switch Int32(ent.pointee.fts_info) {
            case FTS_F:
                guard let st = ent.pointee.fts_statp, strcmp(entryName(ent), FinderView.name) != 0 else { continue }
                if stack.isEmpty { total.add(st.pointee) } else { stack[stack.count - 1].seen.add(st.pointee) }
            case FTS_D:
                let path = String(cString: ent.pointee.fts_path)
                let url = URL(fileURLWithPath: path, isDirectory: true)
                let name = url.lastPathComponent
                if Self.isSkipped(name) || excluded.contains(PathKey.foldName(path)) {
                    fts_set(fts, ent, FTS_SKIP)
                    // Çalışma izi olmayan atlanmış klasörün içine bakılmaz; orada çalışılmış olabilir.
                    note(Activity.isTrace(name) ? Activity.trace(at: url) : Self.unknown)
                    continue
                }
                guard let c = candidate(url, name, cancel) else {
                    stack.append(Frame(level: level, path: path))
                    continue
                }
                fts_set(fts, ent, FTS_SKIP)
                context.log.record(c.size, .devArtifact)
                var own = Activity()
                own.add(c.size.newest)
                own.isComplete = c.size.isComplete && c.size.unreadable == 0
                note(own)
                if c.size.bytes > 0, c.size.bytes >= c.pattern.minBytes {
                    part.found.append(c)
                    if !stack.isEmpty { stack[stack.count - 1].isNeeded = true }
                }
            case FTS_DP:
                // Atlanan klasör de buradan geçer; onun için çerçeve açılmamıştır.
                if stack.last?.level == level { close() }
            case FTS_DNR, FTS_ERR, FTS_NS:
                if ent.pointee.fts_errno != ENOENT { note(Self.unknown) }
                if stack.last?.level == level { close() }
            default: break
            }
        }
        while !stack.isEmpty { close() }
        part.activity[start.path, default: Activity()].add(total)
        return part
    }

    private func candidate(_ url: URL, _ name: String, _ cancel: CancelFlag) -> Candidate? {
        let patterns = ArtifactPattern.named(name)
        guard !patterns.isEmpty else { return nil }
        let names = Set((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).subtracting([FinderView.name])
        guard let p = patterns.first(where: { $0.matches(url, names: names) }) else { return nil }
        return Candidate(url: url, names: names, size: DirectorySizer.measure(url, cancel: cancel, releases: p.mayHoldReleases), pattern: p)
    }

    // MARK: Karar

    private func finding(_ c: Candidate, _ activity: [String: Activity], _ projects: inout Projects, _ context: RuleContext) -> Finding {
        let project = projects.root(of: c.url)
        var seen = project.flatMap { activity[$0.path] } ?? Self.unknown
        // Kurulum eski tarihli dosyalar bırakabilir; klasörün kendisi kurulduğu gün oluşur.
        seen.add(DirectorySizer.modificationDate(of: c.url))
        let last = seen.newest ?? c.size.newest
        let days = last.map { Age.days(from: $0, to: context.now) }
        func make(_ confidence: Confidence, _ caution: String?, reason: String = "", quiet: Quiet? = nil) -> Finding {
            Finding(url: c.url, size: c.size.bytes, category: .devArtifact, confidence: confidence, reason: c.pattern.reason + reason,
                    lastModified: last, impact: c.pattern.impact, caution: caution, fileCount: c.size.files, newest: c.size.newest, quiet: quiet)
        }
        if let days, days < c.pattern.quietDays {
            return make(days < 7 ? .low : .medium,
                        days < 30 ? "Yakın zamanda kullanılmış: projede son değişiklik \(Age.ago(days))."
                                  : "Projede son değişiklik \(Age.ago(days)); hâlâ kullanıyor olabilirsin.")
        }
        guard let project, let last, let days, seen.isComplete else { return make(.medium, Self.ageCaution) }
        if let added = context.dateAdded(project).map({ Age.days(from: $0, to: context.now) }), added < c.pattern.quietDays {
            return make(.medium, "Proje bulunduğu klasöre \(Age.ago(added)) eklenmiş; en son ne zaman kullandığını bilmiyoruz.")
        }
        if c.size.releases > 0 { return make(.medium, Self.releaseCaution) }
        let beside = projects.folders(from: c.url, to: project)
        let evidence = ArtifactPattern.Evidence(names: c.names) { name in
            beside.contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) }
        }
        guard c.pattern.isProven(evidence) else { return make(.medium, c.pattern.doubt) }
        return make(.high, nil, reason: " · projede \(days) gündür değişen dosya yok", quiet: Quiet(place: project, since: last))
    }
}

/// Bir klasörün hangi projeye ait olduğu: en yakın git deposu, yoksa tarama kökünün altında proje dosyası olan en üst klasör.
/// Geniş tutmak güvenlidir; projenin başka bir köşesindeki değişiklik de kullanım sayılır.
private struct Projects {
    private enum Kind { case repository, linked, manifest, none }

    private let roots: [(path: String, isInsideRepository: Bool)]
    private var kinds: [String: Kind] = [:]

    init(_ context: RuleContext) {
        roots = context.scanRoots.map { root in
            // Kök bir deponun içindeyse deponun geri kalanı taranmamıştır; orada ne değiştiğini bilemeyiz.
            var dir = root.deletingLastPathComponent(), inside = false
            while dir.path.hasPrefix(context.home.path + "/") {
                if FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path) { inside = true; break }
                dir = dir.deletingLastPathComponent()
            }
            return (root.path, inside)
        }
    }

    /// Projenin tamamını görmediysek nil.
    mutating func root(of artifact: URL) -> URL? {
        // İç içe köklerde en üstteki geçerlidir; daha çok yer görür.
        guard let root = roots.filter({ artifact.path.hasPrefix($0.path + "/") }).min(by: { $0.path.count < $1.path.count }) else { return nil }
        var dir = artifact.deletingLastPathComponent(), best = dir
        while true {
            switch kind(dir) {
            case .repository: return dir
            case .linked, .manifest: best = dir
            case .none: break
            }
            if dir.path.count <= root.path.count { break }
            dir = dir.deletingLastPathComponent()
        }
        return root.isInsideRepository ? nil : best
    }

    /// Öğenin yanından projenin köküne kadar olan klasörler.
    func folders(from artifact: URL, to project: URL) -> [URL] {
        var dir = artifact.deletingLastPathComponent(), out = [dir]
        while dir.path.count > project.path.count { dir = dir.deletingLastPathComponent(); out.append(dir) }
        return out
    }

    private mutating func kind(_ dir: URL) -> Kind {
        if let known = kinds[dir.path] { return known }
        var isFolder: ObjCBool = false
        let fm = FileManager.default
        let k: Kind = if fm.fileExists(atPath: dir.appendingPathComponent(".git").path, isDirectory: &isFolder) {
            isFolder.boolValue ? .repository : .linked
        } else {
            ArtifactPattern.allManifests.contains { fm.fileExists(atPath: dir.appendingPathComponent($0).path) } ? .manifest : .none
        }
        kinds[dir.path] = k
        return k
    }
}
