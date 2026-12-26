import AppKit
import SwiftUI
import Testing
import AppModel
import DiskMonitor
@testable import CleanerApp

private let gb: Int64 = 1_000_000_000

private let usual = DiskPart.split(DiskUsage(total: 245_100_000_000, free: 38_600_000_000, purgeable: 8_400_000_000), safe: .init(20_600_000_000),
                                   cleanable: .init(49_700_000_000), home: .init(157 * gb), trash: .init(2_300_000_000))
private let almostFull = DiskPart.split(DiskUsage(total: 8_000 * gb, free: 40_000_000), safe: .init(gb), cleanable: .init(3 * gb),
                                        home: .init(7_400 * gb), trash: .init(1_000))
private let almostEmpty = DiskPart.split(DiskUsage(total: 994 * gb, free: 975 * gb), safe: .init(12_000), cleanable: .init(90_000_000),
                                         home: .init(2 * gb))
private let unscanned = DiskPart.split(DiskUsage(total: 494 * gb, free: 38 * gb, purgeable: 21 * gb))

private let cases: [(name: String, parts: [DiskPart])] = [("normal", usual), ("dolu", almostFull), ("bos", almostEmpty), ("taranmadi", unscanned)]

/// Genişlik tam orantılı: hiçbir parça görünsün diye şişirilmez, aralarında boşluk ya da çakışma olmaz.
@MainActor @Test(arguments: [CGFloat(600), 744, 1_034, 1_900])
func widthsAreExactlyProportionalToBytes(_ width: CGFloat) {
    for c in cases {
        let layout = LandscapeLayout(c.parts, width: width), total = Double(c.parts.reduce(0) { $0 + $1.bytes })
        #expect(layout.pieces.count == c.parts.count)
        var x: CGFloat = 0
        for p in layout.pieces {
            #expect(abs(p.x - x) < 0.001 && abs(p.width - width * CGFloat(Double(p.part.bytes) / total)) < 0.001)
            x += p.width
        }
        #expect(abs(x - width) < 0.001)
    }
}

/// Her parçanın adı ya üstünde ya altta yazar; üstte yazan sığar.
@MainActor @Test func everyPartIsNamedOnce() {
    for c in cases {
        for width: CGFloat in [600, 744, 1_034] {
            let l = LandscapeLayout(c.parts, width: width)
            #expect(l.inside.count + l.outside.count == c.parts.count)
            #expect(l.inside.allSatisfy { LandscapeLayout.labelWidth($0.part) <= $0.width })
        }
    }
    #expect(LandscapeLayout(usual, width: 1_034).outside.contains { $0.part.kind == .trash })
    #expect(LandscapeLayout(almostFull, width: 744).outside.contains { $0.part.kind == .free })
}

@MainActor @Test func shapesStayInsideTheirOwnWidth() {
    for c in cases {
        let l = LandscapeLayout(c.parts, width: 744)
        for i in l.pieces.indices {
            let box = l.shape(at: i, height: 176).boundingRect, p = l.pieces[i]
            #expect(box.minX >= p.x - 0.01 && box.maxX <= p.x + p.width + 0.01)
            #expect(box.minY > 0 && box.maxY <= 176.01)
        }
    }
    #expect(LandscapeLayout([], width: 744).pieces.isEmpty && LandscapeLayout(usual, width: 0).pieces.isEmpty)
}

@MainActor @Test func voiceOverHearsNameSizeAndShare() {
    let total: Int64 = 1_000
    #expect(LandscapeView.spoken(DiskPart(kind: .free, bytes: 160), total).hasSuffix("diskin yüzde 16"))
    #expect(LandscapeView.spoken(DiskPart(kind: .safe, bytes: 20 * gb, isAtLeast: true), 100 * gb).hasPrefix("Güvenle temizlenir, En az 20"))
    #expect(LandscapeLayout.share(DiskPart(kind: .trash, bytes: 1), of: total) == "yüzde 1'den az")
    #expect(LandscapeLayout.share(DiskPart(kind: .free, bytes: 999), of: total) == "yüzde 99'dan çok")
    #expect(LandscapeLayout.share(DiskPart(kind: .free, bytes: 1_000), of: total) == "yüzde 100")
}

@MainActor @Test func landscapeRendersAtTheExtremes() throws {
    for c in cases {
        for dark in [false, true] {
            let view = VStack(spacing: 0) { Spacer(); LandscapeView(parts: c.parts) }.background(Ufuk.sky)
            let rep = try render(view, "ufuk-\(c.name)\(dark ? "-koyu" : "")", size: CGSize(width: 780, height: 260), dark: dark)
            #expect(rep.pixelsWide >= 780)
        }
    }
}

// MARK: Okunurluk

private func luminance(_ hex: UInt32) -> Double {
    func channel(_ shift: UInt32) -> Double {
        let v = Double((hex >> shift) & 0xFF) / 255
        return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
}

private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
    let (hi, lo) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
    return (hi + 0.05) / (lo + 0.05)
}

/// Yazılar iki temada da en az 4,5:1.
@Test func textIsReadableInBothThemes() {
    var pairs: [(String, Tone, Tone)] = DiskPart.Kind.allCases.map { ("\($0)", Ufuk.text(on: $0), Ufuk.fill($0)) }
    for ground in [Ufuk.canvas, Ufuk.panel, Ufuk.soft] {
        pairs += [("yazı", Ufuk.ink, ground), ("soluk yazı", Ufuk.dim, ground), ("bağlantı", Ufuk.accent, ground)]
    }
    for ground in [Ufuk.canvas, Ufuk.panel] { pairs += [("iyi", Ufuk.good, ground), ("tehlike", Ufuk.danger, ground), ("uyarı", Ufuk.warning, ground)] }
    pairs += [("düğme", Ufuk.onAccent, Ufuk.accent), ("gök üst", Ufuk.ink, Ufuk.skyTop), ("gök alt", Ufuk.ink, Ufuk.skyBottom),
              ("bant", Ufuk.ink, Ufuk.notice), ("bant uyarı", Ufuk.warning, Ufuk.notice)]
    for (name, text, ground) in pairs {
        #expect(contrast(text.light, ground.light) >= 4.5, "\(name), açık")
        #expect(contrast(text.dark, ground.dark) >= 4.5, "\(name), koyu")
    }
}
