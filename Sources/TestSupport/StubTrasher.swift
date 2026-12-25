import Foundation
import Cleaning

public actor StubTrasher: Trasher {
    public struct Boom: Error, LocalizedError {
        public var errorDescription: String? { "izin reddedildi" }
    }

    public private(set) var trashed: [URL] = []
    private let failing: Set<String>
    /// Verilirse öğe gerçekten bu klasöre (sahte Çöp Kutusu) taşınır; yoksa yalnızca kaydedilir.
    private let folder: URL?

    public init(failing: Set<String> = [], folder: URL? = nil) { self.failing = failing; self.folder = folder }

    public func trash(_ url: URL) async throws -> URL? {
        if failing.contains(url.path) { throw Boom() }
        trashed.append(url)
        guard let folder else { return nil }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let place = folder.appendingPathComponent(UUID().uuidString.prefix(6) + " " + url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: place)
        return place
    }
}
