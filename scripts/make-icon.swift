// 1024px simge PNG'si üretir (scripts/make-icon.sh çağırır): swift scripts/make-icon.swift out.png
import SwiftUI
import AppKit

/// Uygulamadaki BreezyMark ile aynı çizim: gökyüzü, güneş, kumsal ve deniz; büyük boyda bir tepe de var.
struct Icon: View {
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 185, style: .continuous) }

    var body: some View {
        ZStack {
            shape
                .fill(LinearGradient(colors: [Color(red: 0.42, green: 0.73, blue: 0.90), Color(red: 0.80, green: 0.92, blue: 0.98)],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.35), radius: 24, y: 14)
            Canvas { context, size in
                let s = size.width
                context.fill(Path(ellipseIn: CGRect(x: s * 0.57, y: s * 0.17, width: s * 0.25, height: s * 0.25)),
                             with: .color(Color(red: 1, green: 0.97, blue: 0.87)))
                context.fill(wave(s, 0.51, 0.10, 4.4, 0.5), with: .color(Color(red: 0.21, green: 0.47, blue: 0.43)))
                context.fill(wave(s, 0.66, 0.065, 5.2, 0.2), with: .color(Color(red: 0.95, green: 0.74, blue: 0.31)))
                context.fill(wave(s, 0.81, 0.045, 6.4, 1.9), with: .color(Color(red: 0.04, green: 0.35, blue: 0.58)))
            }
            .clipShape(shape)
            shape.strokeBorder(.white.opacity(0.25), lineWidth: 4)
        }
        .frame(width: 824, height: 824)
        .frame(width: 1024, height: 1024)
    }

    private func wave(_ s: CGFloat, _ level: CGFloat, _ height: CGFloat, _ speed: CGFloat, _ start: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: s))
        for i in 0...200 {
            let u = CGFloat(i) / 200
            path.addLine(to: CGPoint(x: s * u, y: s * (level - height * sin(u * speed + start))))
        }
        path.addLine(to: CGPoint(x: s, y: s))
        path.closeSubpath()
        return path
    }
}

@MainActor func render(to out: String) {
    let r = ImageRenderer(content: Icon())
    r.scale = 1
    guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { fatalError("render failed") }
    try! png.write(to: URL(fileURLWithPath: out))
}

MainActor.assumeIsolated { render(to: CommandLine.arguments[1]) }
