import Foundation
import CleanerCore

public protocol TreeScanning: Sendable {
    /// İptal edilirse nil. `onNode`, üst iki düzeydeki klasör ve dosyalar bittikçe çağrılır (üst klasörün yolu ile).
    func scan(home: URL, cancel: CancelFlag, onNode: @escaping @Sendable (FolderNode, String) -> Void) -> FolderNode?
}

/// Ev klasörünü tek geçişte ölçer. Her klasör ayrı bir iştir; tek bir dev klasör diğerlerini bekletmez.
/// Boyutlar `du` gibi sayılır: ayrılmış bloklar, hard link bir kez, başka diske geçilmez.
public struct HomeScanner: TreeScanning {
    /// Bundan küçükler tek tek tutulmaz, toplamları tutulur.
    public static let floor: Int64 = 10_000_000
    let floor: Int64
    let workers: Int

    public init(floor: Int64 = HomeScanner.floor, workers: Int = min(8, max(2, ProcessInfo.processInfo.activeProcessorCount))) {
        self.floor = floor; self.workers = workers
    }

    public func scan(home: URL, cancel: CancelFlag = CancelFlag(),
                     onNode: @escaping @Sendable (FolderNode, String) -> Void = { _, _ in }) -> FolderNode? {
        let path = home.path
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        let run = Run(home: path, device: st.st_dev, floor: floor, cancel: cancel, onNode: onNode)
        let group = DispatchGroup()
        for _ in 0..<workers {
            DispatchQueue.global(qos: .userInitiated).async(group: group) { run.work() }
        }
        group.wait()
        return cancel.isSet ? nil : run.result
    }
}

private final class Job {
    let path: String, rel: String, depth: Int
    let parent: Job?
    /// Bölünmeyen bütünün içindeyse çocuklar tek tek tutulmaz.
    var isWhole: Bool
    let keepsChildren: Bool
    let lock = NSLock()
    var pending = 1
    var node: FolderNode
    var links: [UInt64: Int64] = [:]

    init(path: String, rel: String, depth: Int, parent: Job?, isWhole: Bool, inode: UInt64) {
        self.path = path; self.rel = rel; self.depth = depth; self.parent = parent; self.isWhole = isWhole
        keepsChildren = parent.map { $0.keepsChildren && !$0.isWhole } ?? true
        node = FolderNode(path: path, kind: .folder, bytes: 0, files: 0, inode: inode)
    }
}

private final class Run: @unchecked Sendable {
    private let condition = NSCondition()
    private var stack: [Job] = []
    private var open = 1
    private(set) var result: FolderNode?
    private let daily: Set<String>
    private let device: dev_t, floor: Int64, cancel: CancelFlag
    private let onNode: @Sendable (FolderNode, String) -> Void

    private static let appData: Set<String> = ["Library/Application Support", "Library/Containers", "Library/Group Containers"]
    private static let backups = "Library/Application Support/MobileSync"
    /// Önce günlük klasörler biter; Library en sona kalır.
    private static let order = ["Desktop": 3, "Documents": 2, "Downloads": 1, "Library": -1]

    init(home: String, device: dev_t, floor: Int64, cancel: CancelFlag, onNode: @escaping @Sendable (FolderNode, String) -> Void) {
        daily = Set(["Desktop", "Documents", "Downloads"].map { home + "/" + $0 })
        self.device = device; self.floor = floor; self.cancel = cancel; self.onNode = onNode
        stack = [Job(path: home, rel: "", depth: 0, parent: nil, isWhole: false, inode: 0)]
    }

    func work() {
        while true {
            condition.lock()
            while stack.isEmpty, open > 0, !cancel.isSet { condition.wait(until: Date().addingTimeInterval(0.1)) }
            guard let job = stack.popLast(), !cancel.isSet else { condition.broadcast(); condition.unlock(); return }
            condition.unlock()
            let kids = read(job)
            condition.lock()
            stack += kids
            open += kids.count
            if !kids.isEmpty { condition.broadcast() }
            condition.unlock()
            finish(job)
        }
    }

    /// Menüde satırı olan klasörler küçükken de ağaçta kalır.
    private func isDaily(_ path: String) -> Bool { daily.contains(path) }

    private func isWhole(name: String, rel: String, parent: Job, path: String) -> Bool {
        if name == ".git" || name == "node_modules" { return true }
        if parent.rel == Self.backups + "/Backup" { return true }
        if Self.appData.contains(parent.rel) { return rel != Self.backups }
        guard parent.keepsChildren, !parent.isWhole, name.contains(".") else { return false }
        return FilePackage.isPackage(URL(fileURLWithPath: path, isDirectory: true))
    }

    /// Klasörün kendi dosyalarını sayar, alt klasörlerini yeni iş olarak döndürür.
    private func read(_ job: Job) -> [Job] {
        guard let dir = opendir(job.path) else {
            // EDEADLK: içeriği iCloud'da olan klasör; indirilmeden okunamaz ve burada yer kaplamaz.
            if errno == EDEADLK { job.node.cloudFiles += 1 } else if errno != ENOENT { job.node.unreadable += 1 }
            return []
        }
        defer { closedir(dir) }
        let fd = dirfd(dir)
        var folders: [(name: String, inode: UInt64)] = [], names = Set<String>()
        var own = FolderNode(path: job.path, kind: .folder, bytes: 0, files: 0)
        var links: [UInt64: Int64] = [:]
        var newest = Int.min
        while let entry = readdir(dir) {
            // Ad yalnızca gerektiğinde metne çevrilir; dosyaların çoğu için yalnızca ölçü gerekir.
            var st = stat()
            let raw = UnsafeRawPointer(entry).advanced(by: MemoryLayout<dirent>.offset(of: \dirent.d_name)!)
                .assumingMemoryBound(to: CChar.self)
            if raw[0] == 46, raw[1] == 0 || (raw[1] == 46 && raw[2] == 0) { continue }
            guard fstatat(fd, raw, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
                if errno != ENOENT { own.unreadable += 1 }
                continue
            }
            switch st.st_mode & S_IFMT {
            case S_IFREG:
                if raw[0] == 72, strcmp(raw, "HEAD") == 0 { names.insert("HEAD") }
                let bytes = Int64(st.st_blocks) * 512
                if st.st_nlink > 1, links.updateValue(bytes, forKey: UInt64(st.st_ino)) != nil { continue }
                own.bytes += bytes
                if raw[0] == 46, strcmp(raw, FinderView.name) == 0 { own.restBytes += bytes; continue }
                own.files += 1
                newest = max(newest, st.st_mtimespec.tv_sec)
                let inCloud = st.st_flags & UInt32(SF_DATALESS) != 0
                if inCloud { own.cloudFiles += 1; own.cloudBytes += Int64(st.st_size) }
                if bytes >= floor, job.keepsChildren {
                    let file = FolderNode(path: job.path + "/" + String(cString: raw), kind: .file, bytes: bytes,
                                          newest: Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)),
                                          cloudFiles: inCloud ? 1 : 0, cloudBytes: inCloud ? Int64(st.st_size) : 0, inode: UInt64(st.st_ino))
                    own.children.append(file)
                    if job.depth <= 1 { onNode(file, job.path) }
                } else {
                    own.restBytes += bytes; own.restCount += 1
                }
            case S_IFDIR:
                // Başka bir disk ya da bağlı birim (ör. ~/OrbStack) sayılmaz.
                guard st.st_dev == device else { own.mounts += 1; continue }
                let name = String(cString: raw)
                if job.depth == 0, name == ".Trash" { continue }
                if name == "objects" || name == "refs" { names.insert(name) }
                folders.append((name, UInt64(st.st_ino)))
            default: break
            }
        }
        if newest > Int.min { own.newest = Date(timeIntervalSince1970: TimeInterval(newest)) }
        if names.count == 3 { job.isWhole = true }          // çıplak git deposu
        if folders.contains(where: { $0.name == ".git" }) { own.repositories = 1 }
        var kids = folders.map { name, inode in
            let rel = job.rel.isEmpty ? name : job.rel + "/" + name, path = job.path + "/" + name
            return Job(path: path, rel: rel, depth: job.depth + 1, parent: job,
                       isWhole: isWhole(name: name, rel: rel, parent: job, path: path), inode: inode)
        }
        if job.depth == 0 { kids.sort { Self.order[$0.rel, default: 0] < Self.order[$1.rel, default: 0] } }
        job.lock.withLock {
            job.pending += kids.count
            merge(own, links: &links, into: job)
        }
        return kids
    }

    /// Üst klasörün kilidi altında çağrılır. Aynı hard link iki alt klasördeyse üstte bir kez sayılır.
    private func merge(_ part: FolderNode, links: inout [UInt64: Int64], into job: Job) {
        job.node.bytes += part.bytes
        job.node.files += part.files
        job.node.unreadable += part.unreadable
        job.node.cloudFiles += part.cloudFiles
        job.node.cloudBytes += part.cloudBytes
        job.node.repositories += part.repositories
        job.node.mounts += part.mounts
        if let n = part.newest, job.node.newest.map({ n > $0 }) ?? true { job.node.newest = n }
        if part.path == job.path {
            job.node.children += part.children
            job.node.restBytes += part.restBytes
            job.node.restCount += part.restCount
        } else if part.bytes >= floor || isDaily(part.path), job.keepsChildren, !job.isWhole {
            job.node.children.append(part)
        } else {
            job.node.restBytes += part.bytes; job.node.restCount += 1
        }
        if links.count > job.links.count { swap(&links, &job.links) }
        for (inode, bytes) in links where job.links.updateValue(bytes, forKey: inode) != nil {
            job.node.bytes -= bytes
            job.node.files -= 1
        }
    }

    private func finish(_ done: Job) {
        var job = done
        while true {
            guard job.lock.withLock({ job.pending -= 1; return job.pending == 0 }) else { break }
            var node = job.node
            if job.isWhole {
                node = FolderNode(path: node.path, kind: .whole, bytes: node.bytes, files: node.files, newest: node.newest,
                                  unreadable: node.unreadable, cloudFiles: node.cloudFiles, cloudBytes: node.cloudBytes,
                                  repositories: node.repositories, mounts: node.mounts, inode: node.inode)
            } else {
                node.children.sort { $0.bytes > $1.bytes }
            }
            guard let parent = job.parent else { result = node; break }
            if job.depth <= 2, parent.keepsChildren, !parent.isWhole, node.bytes >= floor || isDaily(node.path) { onNode(node, parent.path) }
            parent.lock.withLock { merge(node, links: &job.links, into: parent) }
            job = parent
        }
        condition.lock()
        open -= 1
        if open == 0 { condition.broadcast() }
        condition.unlock()
    }
}
