import Foundation

public enum AppearanceMode: String, Codable, Sendable, CaseIterable {
    case system, light, dark

    public var title: String {
        switch self {
        case .system: "Sistem"
        case .light: "Açık"
        case .dark: "Koyu"
        }
    }
}

public struct SettingsData: Codable, Sendable, Equatable {
    public var profiles: [ProviderProfile]
    public var activeProfileID: UUID?
    public var aiEnabled: Bool
    public var scanRoots: [String]
    public var excludedPaths: [String]
    /// MB; 0 = büyük öğe taraması kapalı.
    public var largeItemThresholdMB: Int
    public var appearance: AppearanceMode

    public init(profiles: [ProviderProfile] = [], activeProfileID: UUID? = nil, aiEnabled: Bool = false,
                scanRoots: [String] = [], excludedPaths: [String] = [], largeItemThresholdMB: Int = 1024,
                appearance: AppearanceMode = .system) {
        self.profiles = profiles; self.activeProfileID = activeProfileID; self.aiEnabled = aiEnabled
        self.scanRoots = scanRoots; self.excludedPaths = excludedPaths
        self.largeItemThresholdMB = largeItemThresholdMB; self.appearance = appearance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try c.decodeIfPresent([ProviderProfile].self, forKey: .profiles) ?? []
        activeProfileID = try c.decodeIfPresent(UUID.self, forKey: .activeProfileID)
        aiEnabled = try c.decodeIfPresent(Bool.self, forKey: .aiEnabled) ?? false
        scanRoots = try c.decodeIfPresent([String].self, forKey: .scanRoots) ?? []
        excludedPaths = try c.decodeIfPresent([String].self, forKey: .excludedPaths) ?? []
        largeItemThresholdMB = try c.decodeIfPresent(Int.self, forKey: .largeItemThresholdMB) ?? 1024
        appearance = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearance) ?? .system
    }

    public var activeProfile: ProviderProfile? { profiles.first { $0.id == activeProfileID } }

    /// Diskteki gerçek adlar kullanılır; harf büyüklüğü farklı iki aday aynı klasörü iki kez ekleyemez.
    public static func defaults(home: URL) -> SettingsData {
        let candidates = ["Developer", "development", "dev", "Projects",
                          "workspace", "workspaces", "src", "code", "Documents", "Desktop"].map { $0.lowercased() }
        let onDisk = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        let roots = onDisk.filter { candidates.contains($0.lowercased()) }
            .sorted { (candidates.firstIndex(of: $0.lowercased())!, $0) < (candidates.firstIndex(of: $1.lowercased())!, $1) }
            .map { home.appendingPathComponent($0).path }
        return SettingsData(scanRoots: roots)
    }

    /// Bozuk dosyadan okunabilen alanları kurtarır; hariç listesi başka bir alanın hatası yüzünden kaybolmaz.
    static func salvage(from data: Data, home: URL) -> SettingsData {
        var out = defaults(home: home)
        guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return out }
        if let v = raw["scanRoots"] as? [String] { out.scanRoots = v }
        if let v = raw["excludedPaths"] as? [String] { out.excludedPaths = v }
        if let v = raw["largeItemThresholdMB"] as? Int { out.largeItemThresholdMB = v }
        if let v = (raw["appearance"] as? String).flatMap(AppearanceMode.init(rawValue:)) { out.appearance = v }
        let profiles = (raw["profiles"] as? [Any] ?? []).compactMap { p in
            (try? JSONSerialization.data(withJSONObject: p)).flatMap { try? JSONDecoder().decode(ProviderProfile.self, from: $0) }
        }
        out.profiles = profiles
        return out
    }
}

public struct SettingsStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    public static var standard: SettingsStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SettingsStore(fileURL: base.appendingPathComponent("CleanerApp/settings.json"))
    }

    public func load(home: URL) -> SettingsData { loadReportingDamage(home: home).settings }

    /// Dosya okunamazsa yedeğini alır, kurtarılabileni döndürür ve yedeğin yerini bildirir.
    public func loadReportingDamage(home: URL) -> (settings: SettingsData, damagedCopy: URL?) {
        guard let data = try? Data(contentsOf: fileURL) else { return (.defaults(home: home), nil) }
        if let decoded = try? JSONDecoder().decode(SettingsData.self, from: data) { return (decoded, nil) }
        let stamp = Int(Date().timeIntervalSince1970)
        let copy = fileURL.deletingPathExtension().appendingPathExtension("bozuk-\(stamp).json")
        try? data.write(to: copy, options: .withoutOverwriting)
        return (.salvage(from: data, home: home), copy)
    }

    public func save(_ settings: SettingsData) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(settings).write(to: fileURL, options: .atomic)
    }
}
