import Foundation
import Testing

/// "Dosyalarının içeriği okunmaz" sözünün kanıtı: kaynak kodda dosya okuyan bir çağrı belirirse bu test düşer.
private enum FileReads {
    static let patterns = [
        #"contentsOf:"#, #"contentsOfFile"#, #"contents\(atPath"#, #"FileHandle"#, #"FileWrapper"#, #"InputStream"#, #"DispatchIO"#,
        #"NSData\b"#, #"\bmmap\("#, #"(?<![\w.])(f|fd|fre)?open(at)?\("#, #"\.resourceBytes"#, #"AsyncBytes"#, #"byReferencing"#,
        #"NSAttributedString\(url"#, #"CGDataProvider"#, #"CGImageSource"#, #"\bAV(URL)?Asset"#, #"PDFDocument"#, #"QLThumbnail"#, #"QuickLook"#,
        #"NSMetadata"#, #"\bMDItem"#, #"icon\(forFile"#, #"\bBundle\((url|path)"#, #"NSFileCoordinator"#, #"copyItem"#, #"\bcopyfile"#,
        #"getxattr"#, #"(?<!\w)Process(\(\)|\.run)"#, #"\bpopen\("#, #"posix_spawn"#, #"contentsEqual"#, #"thumbnail"#, #"\.(data|download|bytes)\(from:"#,
    ]

    static func found(in code: String) -> [String] {
        code.split(separator: "\n").map { $0.replacingOccurrences(of: #"(?<!:)//.*"#, with: "", options: .regularExpression) }.filter { line in
            patterns.contains { line.range(of: $0, options: .regularExpression) != nil }
        }.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

/// Breezy'nin kendi ayar dosyası, kendi temizlik geçmişi ve kendi son tarama özeti. Buraya kullanıcının bir dosyası eklenemez.
private let ownFiles = [
    "Preferences/SettingsStore.swift": "guard let data = try? Data(contentsOf: fileURL) else {",
    "Cleaning/CleanHistory.swift": "(try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([Receipt].self, from: $0) } ?? []",
    "AppModel/LastScan.swift": "private static func read(_ fileURL: URL) -> Data? { try? Data(contentsOf: fileURL) }",
]

@Test func noSourceFileReadsTheUsersFiles() throws {
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources", isDirectory: true)
    let files = try #require(FileManager.default.enumerator(atPath: sources.path)).compactMap { $0 as? String }
        .filter { $0.hasSuffix(".swift") && !$0.hasPrefix("TestSupport/") }
    #expect(files.count > 30)
    for file in files {
        let code = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
        #expect(FileReads.found(in: code) == (ownFiles[file].map { [$0] } ?? []), "\(file)")
    }
}

@Test func fileReadingCallsAreRecognised() {
    for line in ["let d = try Data(contentsOf: url)", "String(contentsOfFile: p)", "FileHandle(forReadingAtPath: p)", "let fd = open(path, O_RDONLY)",
                 "fopen(path, \"r\")", "NSWorkspace.shared.icon(forFile: p)", "fm.contents(atPath: p)", "let p = Process()",
                 "let u = URL(string: \"https://x\")!; let d = try Data(contentsOf: f)", "try Process.run(cat, arguments: [p])"] {
        #expect(FileReads.found(in: line).count == 1, "\(line)")
    }
    for line in ["fm.contentsOfDirectory(at: url)", "NSWorkspace.shared.open(url)", "fts_open(&argv, 0, nil)", "// Data(contentsOf: url)", "openApps()"] {
        #expect(FileReads.found(in: line).isEmpty, "\(line)")
    }
}
