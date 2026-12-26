import SwiftUI
import AppModel
import DiskMonitor

/// Genel bakışın başlığı: ne kadar boş, yeri ne kaplıyor, ne kadarı güvenle temizlenebilir.
struct DiskHero<Actions: View>: View {
    @Environment(ScanViewModel.self) private var model
    @ViewBuilder let actions: Actions

    private var cleanable: MenuSummary { model.summary(.overview) }

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Theme.aurora)
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Bu Mac'in diski").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                        Text(DiskText.free(model.disk))
                            .font(.system(size: 38, weight: .heavy)).monospacedDigit().foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    actions
                }
                if let disk = model.disk { bar(disk) }
            }
            .padding(.horizontal, 26).padding(.vertical, 20)
        }
        .fixedSize(horizontal: false, vertical: true)
        .shadow(color: Theme.aubergine.opacity(0.35), radius: 22, y: 10)
    }

    private var detail: String {
        guard let disk = model.disk else { return "Disk durumu şu an okunamıyor; bu, diskin dolu olduğu anlamına gelmez." }
        var parts = ["Toplam \(Format.bytes(disk.total)), kullanılan \(Format.bytes(disk.used))"]
        if disk.purgeable > 0 { parts.append("macOS gerektiğinde \(Format.bytes(disk.purgeable)) daha açabilir") }
        if let trash = model.trash, trash.bytes > 0 {
            parts.append("Çöp Kutusu'nda \(trash.unreadable > 0 ? "en az " : "")\(Format.bytes(trash.bytes)) bekliyor")
        }
        return parts.joined(separator: " • ")
    }

    private struct Part: Identifiable {
        let id: String
        let bytes: Int64
        let color: Color
    }

    private func parts(_ disk: DiskUsage) -> [Part] {
        let clean = min(cleanable.bytes, disk.used)
        // Ev klasörü ölçülmediyse kullanılan alan tek parça gösterilir. Ölçülemeyen kısım her zaman farktan bulunur.
        let files = !model.files.isMeasured ? 0 : max(0, min((model.files.tree?.bytes ?? 0) - clean, disk.used - clean))
        return [
            Part(id: "Temizlenebilir", bytes: clean, color: Theme.mint),
            Part(id: "Dosyaların", bytes: files, color: Theme.amber),
            Part(id: files > 0 ? "macOS ve diğer" : "Kullanılan", bytes: disk.used - clean - files, color: Theme.teal),
            Part(id: "macOS açabilir", bytes: disk.purgeable, color: .white.opacity(0.45)),
            Part(id: "Boş", bytes: disk.free, color: .white.opacity(0.16)),
        ].filter { $0.bytes > 0 }
    }

    private func bar(_ disk: DiskUsage) -> some View {
        let parts = parts(disk)
        return VStack(alignment: .leading, spacing: 9) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(parts) { p in
                        Rectangle().fill(p.color)
                            .frame(width: max(3, (g.size.width - CGFloat(parts.count - 1) * 2) * CGFloat(p.bytes) / CGFloat(max(1, disk.total))))
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 14)
            .clipShape(Capsule())
            // Dar pencerede adlar kısalmaz, sığmayan parça alt satıra iner.
            FlowLayout(spacing: 16, lineSpacing: 6) {
                ForEach(parts) { p in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).fill(p.color).frame(width: 10, height: 10)
                        Text(p.id).fontWeight(.semibold)
                        Text(Format.bytes(p.bytes)).monospacedDigit().opacity(0.8)
                    }
                    .font(.system(size: 11.5)).foregroundStyle(.white).lineLimit(1).fixedSize()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.map { "\($0.id) \(Format.bytes($0.bytes))" }.joined(separator: ", "))
    }
}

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

    /// Sayının yanında bilinmesi gereken.
    func note(hasFDA: Bool) -> String? {
        switch state {
        case .partial: hasFDA ? "macOS bazı klasörleri okutmuyor" : "Tam Disk Erişimi eksik"
        case .stale: scannedAt.map { "\($0.formatted(.relative(presentation: .named).locale(Format.locale))) tarandı" }
        default: nil
        }
    }
}
