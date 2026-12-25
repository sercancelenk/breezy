import AppKit

public protocol Trasher: Sendable {
    /// Öğenin Çöp Kutusu'ndaki yeni yerini döndürür.
    func trash(_ url: URL) async throws -> URL?
}

public struct WorkspaceTrasher: Trasher {
    public init() {}

    public func trash(_ url: URL) async throws -> URL? {
        try await recycle(url)
    }

    @MainActor
    private func recycle(_ url: URL) async throws -> URL? {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL?, Error>) in
            NSWorkspace.shared.recycle([url]) { places, error in
                if let error { c.resume(throwing: error) } else { c.resume(returning: places[url] ?? places.values.first) }
            }
        }
    }
}
