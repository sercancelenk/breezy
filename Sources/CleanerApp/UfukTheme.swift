import AppKit
import SwiftUI
import DiskMonitor
import AppModel

/// Açık ve koyu temadaki iki rengi birlikte tutar; okunurluk testte bu değerlerden ölçülür.
struct Tone: Equatable, Sendable {
    let light: UInt32
    let dark: UInt32

    var color: Color { Theme.dynamic(light: light, dark: dark) }
}

/// "Ufuk" renkleri: gökyüzü, deniz, kumsal ve tepeler.
enum Ufuk {
    static let canvas = Tone(light: 0xF2F8FC, dark: 0x0F1D28)
    static let panel = Tone(light: 0xFFFFFF, dark: 0x192B38)
    static let soft = Tone(light: 0xE6EFF5, dark: 0x26404F)
    static let line = Tone(light: 0xD5E2EA, dark: 0x2B4250)
    static let ink = Tone(light: 0x0F2A3D, dark: 0xEAF4FA)
    static let dim = Tone(light: 0x486273, dark: 0xA9C0CD)
    static let accent = Tone(light: 0x0A5A94, dark: 0x9FD4F5)
    static let onAccent = Tone(light: 0xFFFFFF, dark: 0x07202F)
    static let good = Tone(light: 0x1C6D50, dark: 0x8BD8B5)
    static let warning = Tone(light: 0x8A5200, dark: 0xF5C869)
    static let danger = Tone(light: 0xB3263E, dark: 0xFFA3AF)
    static let notice = Tone(light: 0xFDF0CF, dark: 0x44391D)

    static let skyTop = Tone(light: 0xA9D6F2, dark: 0x1B3A55)
    static let skyBottom = Tone(light: 0xE6F4FB, dark: 0x37607A)
    static let farHills = Tone(light: 0xC3DDE6, dark: 0x2C5168)
    static let sun = Tone(light: 0xFFF8DF, dark: 0xE8EEF0)

    private static let night = Tone(light: 0x2B1F00, dark: 0x2B1F00)
    private static let white = Tone(light: 0xFFFFFF, dark: 0xFFFFFF)

    static func fill(_ kind: DiskPart.Kind) -> Tone {
        switch kind {
        case .system: Tone(light: 0x2C5F6C, dark: 0x1B4550)
        case .files, .used: Tone(light: 0x36796E, dark: 0x2F7469)
        case .trash: Tone(light: 0x7D6853, dark: 0x6F6052)
        case .decide, .cleanable: Tone(light: 0xF8DC9F, dark: 0xB98F49)
        case .safe: Tone(light: 0xF3BD4E, dark: 0xE0A83C)
        case .purgeable: Tone(light: 0xC9E6EE, dark: 0x3F7186)
        case .free: Tone(light: 0x6FBCE0, dark: 0x2B6A8C)
        }
    }

    /// Parçanın üstündeki yazı.
    static func text(on kind: DiskPart.Kind) -> Tone {
        switch kind {
        case .system, .files, .used, .trash: white
        case .decide, .safe, .cleanable: night
        case .purgeable, .free: Tone(light: 0x0B2838, dark: 0xFFFFFF)
        }
    }

    static var sky: LinearGradient {
        LinearGradient(colors: [skyTop.color, skyBottom.color], startPoint: .top, endPoint: .bottom)
    }
}

extension DiskPart.Kind {
    var title: String {
        switch self {
        case .system: "macOS ve diğer"
        case .used: "Kullanılan"
        case .files: "Dosyaların"
        case .trash: "Çöp Kutusu"
        case .decide: "Sen karar ver"
        case .safe: "Güvenle temizlenir"
        case .cleanable: "Temizlenebilir"
        case .purgeable: "macOS açabilir"
        case .free: "Boş"
        }
    }
}

extension DiskPart {
    var sizeText: String { (isAtLeast ? "En az " : "") + Format.bytes(bytes) }
}
