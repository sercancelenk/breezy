import Foundation
import CleanerCore
import DiskScanner

/// Tarama sırasında okunamayan yerler; sonuçların "en az" diye gösterilmesi gereken kategorileri söyler.
public final class ScanLog: @unchecked Sendable {
    private let lock = NSLock()
    private var incomplete: Set<FindingCategory> = []

    public init() {}

    public var incompleteCategories: Set<FindingCategory> { lock.withLock { incomplete } }

    func record(_ size: SizeResult, _ category: FindingCategory) {
        if size.unreadable > 0 { lock.withLock { _ = incomplete.insert(category) } }
    }

    /// Klasör yoksa boş liste; var ama açılamıyorsa kategori eksik sayılır.
    func children(of dir: URL, _ category: FindingCategory, options: FileManager.DirectoryEnumerationOptions = []) -> [URL] {
        do {
            // Yol, verilen klasörün yazımıyla kurulur; ağaç ve bulgular aynı öğeyi aynı yolla tanır.
            return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: options)
                .map { dir.appendingPathComponent($0.lastPathComponent, isDirectory: $0.hasDirectoryPath) }
        } catch {
            if FileManager.default.fileExists(atPath: dir.path) { lock.withLock { _ = incomplete.insert(category) } }
            return []
        }
    }
}
