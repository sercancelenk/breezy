import SwiftUI
import AppModel
import CleanerCore
import DiskMonitor

/// Güvenin sorulduğu her yerde aynı söz. Kodda karşılığı `PrivacyPromiseTests` ile korunur.
enum Promise {
    static let line = "Breezy yalnızca ad, yer, boyut ve tarihe bakar; dosyalarını açıp okumaz."
}

enum DiskText {
    static func free(_ disk: DiskUsage?) -> String { disk.map { "\(Format.bytes($0.free)) boş" } ?? "Ölçülemedi" }
}

extension MenuSummary {
    /// Menüde ve sayfa başlığında yazan metin.
    var text: String {
        switch state {
        case .notScanned: "Taranmadı"
        case .clean: "Temiz"
        case .scanning: scannedAt == nil ? "Taranıyor…" : Format.bytes(bytes)
        case .found: Format.bytes(bytes)
        case .partial: "En az \(Format.bytes(bytes))"
        case .stale: Format.bytes(bytes)
        }
    }

    /// Dar satırda: "≥ 2 GB". Taranmamış satır boş görünmesin diye çizgi yazar; tam metin ipucunda.
    var shortText: String {
        switch state {
        case .notScanned: "–"
        case .partial: "≥ \(Format.bytes(bytes))"
        default: text
        }
    }

    /// Taramanın yaşı: "2 saat önce tarandı".
    var age: String? { scannedAt.map { "\(Format.ago($0)) tarandı" } }

    /// Sayının yanında bilinmesi gereken.
    func note(hasFDA: Bool) -> String? {
        if isSaved { return age }
        return switch state {
        case .partial: hasFDA ? "macOS bazı klasörleri okutmuyor" : "Tam Disk Erişimi eksik"
        case .stale: age
        default: nil
        }
    }
}
