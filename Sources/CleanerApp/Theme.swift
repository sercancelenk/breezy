import SwiftUI
import AppKit
import CleanerCore

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Bütün ekranların ortak renkleri; değerleri `Ufuk`tan gelir.
enum Theme {
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        })
    }

    static var canvas: Color { Ufuk.canvas.color }
    static var card: Color { Ufuk.panel.color }
    static var cardHover: Color { Ufuk.soft.color }
    static var stroke: Color { Ufuk.line.color }
    static var textPrimary: Color { Ufuk.ink.color }
    static var textSecondary: Color { Ufuk.dim.color }
    static var accent: Color { Ufuk.accent.color }
    static var onAccent: Color { Ufuk.onAccent.color }
    static var good: Color { Ufuk.good.color }
    static var warning: Color { Ufuk.warning.color }
    static var danger: Color { Ufuk.danger.color }
}

extension FindingCategory {
    var symbol: String {
        switch self {
        case .cache: "archivebox.fill"
        case .logs: "doc.text.fill"
        case .homebrew: "cup.and.saucer.fill"
        case .xcode: "hammer.fill"
        case .devArtifact: "shippingbox.fill"
        case .devCache: "tray.full.fill"
        case .large: "externaldrive.fill"
        case .backup: "iphone.gen3"
        case .installers: "arrow.down.app.fill"
        }
    }
}

// MARK: Buton stilleri

/// Birincil buton: ekrandaki tek ana eylem.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(Theme.accent, in: Capsule())
            .brightness(hovering ? 0.05 : 0)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// İkincil buton: açık/koyu temaya uyumlu yumuşak kapsül.
struct SoftButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(hovering ? Theme.cardHover : Theme.card, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}

// MARK: Parçalar

struct CardBackground: ViewModifier {
    var highlighted = false

    func body(content: Content) -> some View {
        content
            .background(highlighted ? Theme.cardHover : Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
    }
}

extension View {
    func card(highlighted: Bool = false) -> some View { modifier(CardBackground(highlighted: highlighted)) }
}

extension Impact {
    /// Geri dönüşü zor ya da kullanıcının kendi verisi.
    var isSevere: Bool { regeneration == .never || risk >= .high || userData }

    var tint: Color {
        if isSevere { return Theme.danger }
        if regeneration == .manual || risk >= .medium { return Theme.warning }
        return Theme.good
    }
}

/// "Silersem ne olur?" rozeti: geri gelme durumu ve (AI değerlendirdiyse) ✨.
struct ImpactPill: View {
    let impact: Impact

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: impact.regeneration == .never ? "exclamationmark.triangle.fill" : "arrow.triangle.2.circlepath")
            Text(impact.userData ? "Kullanıcı verisi olabilir" : impact.regeneration.title)
            if impact.fromAI { Image(systemName: "sparkles") }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(impact.tint.opacity(0.18), in: Capsule())
    }
}

/// Seçim işareti gibi yuvarlak onay.
struct CheckCircle: View {
    let on: Bool
    var locked = false
    /// İçinden bir şeyler seçili.
    var mixed = false

    var body: some View {
        ZStack {
            if locked { Image(systemName: "lock.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textSecondary) }
            Circle().strokeBorder(on || locked ? Color.clear : Theme.textSecondary, lineWidth: 1.5)
            if mixed, !on, !locked { RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 10, height: 3) }
            if on {
                Circle().fill(Theme.accent)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.onAccent)
            }
        }
        .frame(width: 22, height: 22)
        .animation(.spring(duration: 0.2), value: on)
    }
}

enum Format {
    static let locale = Locale(identifier: "tr_TR")

    static func bytes(_ n: Int64) -> String {
        n == 0 ? "0 KB" : n.formatted(.byteCount(style: .file).locale(locale))
    }

    static func ago(_ date: Date) -> String { date.formatted(.relative(presentation: .named).locale(locale)) }

    /// Cümle başı için: "2 saat önce tarandı" → aynı, "dün" → "Dün".
    static func sentence(_ text: String) -> String { String(text.prefix(1)).uppercased(with: locale) + String(text.dropFirst()) }
}

/// Öğeleri satır satır sarar; her öğe kendi doğal genişliğinde kalır.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    /// Satırlar arası; verilmezse `spacing`.
    var lineSpacing: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = arrange(subviews, width: bounds.width)
        for (s, p) in zip(subviews, r.origins) { s.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified) }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxW: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > width { x = 0; y += rowH + (lineSpacing ?? spacing); rowH = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += sz.width + spacing; rowH = max(rowH, sz.height); maxW = max(maxW, x - spacing)
        }
        return (origins, CGSize(width: maxW, height: y + rowH))
    }
}
