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
    /// Varsayılan proje köklerinin hangi listeden geldiği; yeni adlar yalnızca listesine dokunmamış kullanıcıya eklenir.
    public var rootsRevision: Int

    public init(profiles: [ProviderProfile] = [], activeProfileID: UUID? = nil, aiEnabled: Bool = false,
                scanRoots: [String] = [], excludedPaths: [String] = [], largeItemThresholdMB: Int = 1024,
                appearance: AppearanceMode = .system, rootsRevision: Int = Self.currentRoots) {
        self.rootsRevision = rootsRevision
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
        rootsRevision = try c.decodeIfPresent(Int.self, forKey: .rootsRevision) ?? 1
    }

    public var activeProfile: ProviderProfile? { profiles.first { $0.id == activeProfileID } }

    /// Diskteki gerçek adlar kullanılır; harf büyüklüğü farklı iki aday aynı klasörü iki kez ekleyemez.
    public static func defaults(home: URL) -> SettingsData {
        SettingsData(scanRoots: roots(home: home, revision: currentRoots))
    }

    public static let currentRoots = 2
    private static let firstRoots = ["Developer", "development", "dev", "Projects", "workspace", "workspaces", "src", "code", "Documents", "Desktop"]
    /// JetBrains ve Android Studio'nun varsayılan proje klasörleri ile yaygın depo klasörleri.
    private static let secondRoots = ["IdeaProjects", "PycharmProjects", "WebstormProjects", "GolandProjects", "AndroidStudioProjects", "GitHub", "git", "repos"]

    private static func roots(home: URL, revision: Int) -> [String] {
        let candidates = (firstRoots + (revision < 2 ? [] : secondRoots)).map { $0.lowercased() }
        let onDisk = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        return onDisk.filter { candidates.contains($0.lowercased()) }
            .sorted { (candidates.firstIndex(of: $0.lowercased())!, $0) < (candidates.firstIndex(of: $1.lowercased())!, $1) }
            .map { home.appendingPathComponent($0).path }
    }

    /// Eski sürümün kökleri hiç değiştirilmediyse yeni varsayılanlar eklenir; kullanıcının kendi listesine dokunulmaz.
    func upgraded(home: URL) -> SettingsData {
        guard rootsRevision < Self.currentRoots else { return self }
        var out = self
        if Set(scanRoots) == Set(Self.roots(home: home, revision: rootsRevision)) { out.scanRoots = Self.roots(home: home, revision: Self.currentRoots) }
        out.rootsRevision = Self.currentRoots
        return out
    }

    /// Bozuk dosyadan okunabilen alanları kurtarır. `exclusionsIntact` yalnızca hariç listesi eksiksiz okunduysa doğrudur.
    static func salvage(from data: Data, home: URL) -> (settings: SettingsData, exclusionsIntact: Bool) {
        var out = defaults(home: home)
        guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return (out, false) }
        func strings(_ key: String) -> (values: [String], intact: Bool)? {
            guard let list = raw[key] as? [Any] else { return raw[key] == nil ? ([], true) : nil }
            let values = list.compactMap { $0 as? String }
            return (values, values.count == list.count)
        }
        if raw["scanRoots"] != nil, let roots = strings("scanRoots") { out.scanRoots = roots.values }
        let excluded = strings("excludedPaths")
        out.excludedPaths = excluded?.values ?? []
        if let v = raw["largeItemThresholdMB"] as? Int { out.largeItemThresholdMB = v }
        if let v = raw["aiEnabled"] as? Bool { out.aiEnabled = v }
        if let v = (raw["appearance"] as? String).flatMap(AppearanceMode.init(rawValue:)) { out.appearance = v }
        out.profiles = (raw["profiles"] as? [Any] ?? []).compactMap { p in
            guard let object = p as? [String: Any], let json = try? JSONSerialization.data(withJSONObject: object) else { return nil }
            return try? JSONDecoder().decode(ProviderProfile.self, from: json)
        }
        let active = (raw["activeProfileID"] as? String).flatMap(UUID.init(uuidString:))
        out.activeProfileID = out.profiles.contains { $0.id == active } ? active : nil
        if out.activeProfileID == nil { out.aiEnabled = false }
        return (out, excluded?.intact ?? false)
    }
}

public struct SettingsStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    public static var standard: SettingsStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SettingsStore(fileURL: base.appendingPathComponent("CleanerApp/settings.json"))
    }

    public struct Damage: Sendable, Equatable {
        /// nil = yedek alınamadı; kullanıcı onaylamadan eski dosyanın üzerine yazılmamalı.
        public let backup: URL?
        public let exclusionsIntact: Bool
    }

    public func load(home: URL) -> SettingsData { loadReportingDamage(home: home).settings }

    /// Dosya okunamazsa yedeğini alır, kurtarılabileni döndürür ve hasarı bildirir.
    public func loadReportingDamage(home: URL) -> (settings: SettingsData, damage: Damage?) {
        guard let data = try? Data(contentsOf: fileURL) else {
            let exists = FileManager.default.fileExists(atPath: fileURL.path)
            return (.defaults(home: home), exists ? Damage(backup: nil, exclusionsIntact: false) : nil)
        }
        if let decoded = try? JSONDecoder().decode(SettingsData.self, from: data) {
            let current = decoded.upgraded(home: home)
            // Bir kez yazılır; sonradan açılan bir klasör listeyi eski haline döndüremez.
            if current != decoded { try? save(current) }
            return (current, nil)
        }
        let copy = fileURL.deletingPathExtension().appendingPathExtension("bozuk-\(UUID().uuidString.prefix(8)).json")
        let saved = (try? data.write(to: copy, options: .withoutOverwriting)) != nil
        let rescued = SettingsData.salvage(from: data, home: home)
        return (rescued.settings, Damage(backup: saved ? copy : nil, exclusionsIntact: rescued.exclusionsIntact))
    }

    public func save(_ settings: SettingsData) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(settings).write(to: fileURL, options: .atomic)
    }
}
