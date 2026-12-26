import AppKit
import SwiftUI
import AppModel

/// Manzaranın ölçüsü. Genişlikler baytlarla tam orantılıdır, küçük parçalar şişirilmez; tepelerin yüksekliği süstür.
struct LandscapeLayout: Equatable {
    struct Piece: Equatable, Identifiable {
        let part: DiskPart
        let x: CGFloat
        let width: CGFloat
        /// Adı ve boyutu kendi genişliğine sığıyorsa üstüne, sığmıyorsa alttaki satıra yazılır.
        let isLabelInside: Bool
        var id: DiskPart.Kind { part.kind }
    }

    let pieces: [Piece]
    let width: CGFloat

    static let labelInset: CGFloat = 10
    static var titleFont: NSFont { .systemFont(ofSize: 12.5) }
    static var sizeFont: NSFont { .monospacedDigitSystemFont(ofSize: 15, weight: .bold) }

    init(_ parts: [DiskPart], width: CGFloat) {
        let total = parts.reduce(0.0) { $0 + Double($1.bytes) }
        self.width = width
        guard total > 0, width > 0 else { pieces = []; return }
        var before = 0.0
        pieces = parts.map { p in
            let x = CGFloat(before / total) * width
            before += Double(p.bytes)
            let w = CGFloat(before / total) * width - x
            return Piece(part: p, x: x, width: w, isLabelInside: Self.labelWidth(p) <= w)
        }
    }

    static func labelWidth(_ part: DiskPart) -> CGFloat {
        func measure(_ s: String, _ font: NSFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }
        return ceil(max(measure(part.kind.title, titleFont), measure(part.sizeText, sizeFont))) + labelInset * 2
    }

    var inside: [Piece] { pieces.filter(\.isLabelInside) }
    var outside: [Piece] { pieces.filter { !$0.isLabelInside } }

    /// Parçanın diskteki payı; sıfırdan büyük bir pay "%0" görünmez.
    static func share(_ part: DiskPart, of total: Int64) -> String {
        guard total > 0 else { return "" }
        let p = Double(part.bytes) / Double(total) * 100
        return p < 1 ? "yüzde 1'den az" : p > 99 && part.bytes < total ? "yüzde 99'dan çok" : "yüzde \(Int(p.rounded()))"
    }

    // MARK: Biçim

    /// Verilen noktada yüzeyin yüksekliği, alttan yukarıya, 0...1.
    private static func surface(_ kind: DiskPart.Kind, _ u: CGFloat) -> CGFloat {
        switch kind {
        case .free: 0.36 + 0.009 * sin(u * 62)
        case .purgeable: 0.42 + 0.011 * sin(u * 50)
        case .decide, .safe, .cleanable: 0.72 + 0.125 * sin(u * 10.9 + 0.6)
        default: 0.64 + 0.125 * sin(u * 10.9 + 0.6) + 0.05 * sin(u * 27)
        }
    }

    /// Parçanın dolgusu. Yüzey komşusuyla kesintisiz birleşir; kenarlar yine de tam sayının olduğu yerdedir.
    /// `underlap`: sıradaki parçanın altında kalan pay; çizimde aradan ince bir çizgi görünmesin diye.
    func shape(at index: Int, height: CGFloat, underlap: CGFloat = 0) -> Path {
        let piece = pieces[index]
        let start = index == 0 ? nil : Self.edge(pieces, index - 1, width)
        var path = Path()
        path.move(to: CGPoint(x: piece.x, y: height))
        let steps = max(2, Int(piece.width / 4))
        for i in 0...steps {
            let x = piece.x + piece.width * CGFloat(i) / CGFloat(steps)
            path.addLine(to: CGPoint(x: x, y: height * (1 - Self.height(piece, at: x, from: start, width))))
        }
        if underlap > 0, index < pieces.count - 1, let top = path.currentPoint {
            path.addLine(to: CGPoint(x: top.x + underlap, y: top.y))
        }
        path.addLine(to: CGPoint(x: path.currentPoint?.x ?? piece.x, y: height))
        path.closeSubpath()
        return path
    }

    /// Parçanın sağ kenarındaki yükseklik.
    private static func edge(_ pieces: [Piece], _ index: Int, _ width: CGFloat) -> CGFloat {
        var level: CGFloat?
        for p in pieces[0...index] { level = height(p, at: p.x + p.width, from: level, width) }
        return level ?? 0
    }

    private static func height(_ p: Piece, at x: CGFloat, from start: CGFloat?, _ width: CGFloat) -> CGFloat {
        let own = surface(p.part.kind, x / width)
        guard let start else { return own }
        let t = min(1, max(0, (x - p.x) / 46))
        return start + (own - start) * t * t * (3 - 2 * t)
    }
}

/// Diskin manzarası: solda tepeler, ortada kumsal, sağda deniz. Boş alan deniz, temizlenebilir alan kumsaldır.
struct LandscapeView: View {
    let parts: [DiskPart]
    /// Bir sayfası olan parçalar düğmedir; nil ise yalnızca gösterilir.
    var action: (DiskPart.Kind) -> (() -> Void)? = { _ in nil }

    static let height: CGFloat = 176

    var body: some View {
        // Yükseklik içerikten gelsin diye genişlik ayrı ölçülür.
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { g in
                strip(LandscapeLayout(parts, width: g.size.width))
            }
            .frame(height: Self.height)
            LandscapeLegend(parts: parts, action: action)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Diskin durumu")
    }

    private func strip(_ layout: LandscapeLayout) -> some View {
        ZStack(alignment: .topLeading) {
            LandscapeCanvas(parts: parts)
            ForEach(layout.pieces) { p in
                segment(p, total: total)
                    .frame(width: p.width, height: Self.height * 0.56)
                    .offset(x: p.x, y: Self.height * 0.44)
            }
        }
    }

    private var total: Int64 { parts.reduce(0) { $0 + $1.bytes } }

    @ViewBuilder private func segment(_ p: LandscapeLayout.Piece, total: Int64) -> some View {
        let kind = p.part.kind
        let label = VStack(alignment: .leading, spacing: 1) {
            if p.isLabelInside {
                Text(kind.title).font(Font(LandscapeLayout.titleFont))
                Text(p.part.sizeText).font(Font(LandscapeLayout.sizeFont))
            }
        }
        .lineLimit(1).fixedSize()
        .foregroundStyle(Ufuk.text(on: kind).color)
        .padding(.leading, LandscapeLayout.labelInset).padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .help("\(kind.title): \(p.part.sizeText)")

        Group {
            if p.isLabelInside, let open = action(kind) { Button(action: open) { label }.buttonStyle(.plain) } else { label }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(p.part, total))
        .accessibilityAddTraits(action(kind) == nil ? [] : .isButton)
        .accessibilityAction { action(kind)?() }
        // Sığmayan parça alttaki satırdadır; iki kez okunmaz, klavyeyle iki kez durulmaz.
        .accessibilityHidden(!p.isLabelInside)
    }

    static func spoken(_ part: DiskPart, _ total: Int64) -> String {
        "\(part.kind.title), \(part.sizeText), diskin \(LandscapeLayout.share(part, of: total))"
    }
}

/// Manzaranın yalnızca çizimi; iç sayfaların başlığında yazısız kullanılır.
struct LandscapeCanvas: View {
    let parts: [DiskPart]

    var body: some View {
        Canvas { context, size in
            let layout = LandscapeLayout(parts, width: size.width)
            context.fill(Self.farHills(size), with: .color(Ufuk.farHills.color))
            for i in layout.pieces.indices {
                context.fill(layout.shape(at: i, height: size.height, underlap: 1), with: .color(Ufuk.fill(layout.pieces[i].part.kind).color))
            }
        }
        .accessibilityHidden(true)
    }

    /// Uzaktaki soluk tepeler; veri taşımaz.
    private static func farHills(_ size: CGSize) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        for i in 0...60 {
            let u = CGFloat(i) / 60
            let wave: CGFloat = 0.136 * sin(u * 8.3 + 2) + 0.057 * sin(u * 18.5)
            path.addLine(to: CGPoint(x: size.width * u, y: size.height * (0.34 - wave)))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        return path
    }
}

/// Şeritte adı sığmayan parçalar: en küçükleri de okunur kalır.
private struct LandscapeLegend: View {
    let parts: [DiskPart]
    let action: (DiskPart.Kind) -> (() -> Void)?
    @State private var width: CGFloat = 0

    var body: some View {
        let outside = LandscapeLayout(parts, width: width).outside
        let total = parts.reduce(0) { $0 + $1.bytes }
        FlowLayout(spacing: 16, lineSpacing: 4) {
            ForEach(outside) { p in
                let kind = p.part.kind
                let label = HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(Ufuk.fill(kind).color)
                        .strokeBorder(Ufuk.dim.color, lineWidth: 1).frame(width: 11, height: 11)
                    Text(kind.title)
                    Text(p.part.sizeText).fontWeight(.semibold).monospacedDigit()
                }
                .font(.system(size: 12)).foregroundStyle(Ufuk.ink.color).lineLimit(1).fixedSize()
                Group {
                    if let open = action(kind) { Button(action: open) { label }.buttonStyle(.plain) } else { label }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(LandscapeView.spoken(p.part, total))
                .accessibilityAddTraits(action(kind) == nil ? [] : .isButton)
                .accessibilityAction { action(kind)?() }
            }
        }
        .padding(.horizontal, LandscapeLayout.labelInset).padding(.vertical, outside.isEmpty ? 0 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}
