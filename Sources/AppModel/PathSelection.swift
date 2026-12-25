import Foundation

/// Ağaçtaki seçim: bir klasör seçiliyse içindekiler ona dahildir. Böylece hiçbir bayt iki kez sayılmaz,
/// hiçbir öğe iki kez taşınmaz.
public struct PathSelection: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case off, on
        /// Üstteki bir klasör seçili.
        case included
        /// İçinden bir şeyler seçili.
        case mixed
    }

    public private(set) var paths: Set<String> = []

    public init() {}

    public func state(_ path: String) -> State {
        if paths.contains(path) { return .on }
        if paths.contains(where: { path.hasPrefix($0 + "/") }) { return .included }
        return paths.contains { $0.hasPrefix(path + "/") } ? .mixed : .off
    }

    /// Klasör seçilince içinden önce seçilenler ona katılır. Dahil olan öğe ayrıca değiştirilemez.
    public mutating func toggle(_ path: String) {
        switch state(path) {
        case .on: paths.remove(path)
        case .included: break
        case .off, .mixed:
            paths = paths.filter { !$0.hasPrefix(path + "/") }
            paths.insert(path)
        }
    }

    public mutating func keep(where isKept: (String) -> Bool) { paths = paths.filter(isKept) }
}
