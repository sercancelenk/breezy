import SwiftUI
import AppModel
import CleanerCore

enum Metrics {
    /// Yüzen kenar çubuğu ve kenar boşluğu; sayfalar bunun sağında başlar.
    static let sidebar: CGFloat = 246
    static let margin: CGFloat = 28
}

extension View {
    /// Gökyüzü kenar çubuğunun altında da sürer.
    func underSky() -> some View {
        background { Ufuk.sky.padding(.leading, -Metrics.sidebar) }
    }
}

/// İç sayfaların başlığı: ad, özet, düğmeler ve diskin manzarası.
struct SkyHeader<Buttons: View>: View {
    @Environment(ScanViewModel.self) private var model
    let title: String
    let detail: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 30, weight: .regular)).lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                    Text(detail).font(.system(size: 14)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                HStack(spacing: 8) { buttons }.padding(.top, 4)
            }
            .padding(.horizontal, Metrics.margin).padding(.top, 30)
            LandscapeCanvas(parts: model.diskParts).frame(height: 62).padding(.top, 12)
        }
        .underSky()
    }
}

/// Taranan sayfaların başlığı; menü satırıyla aynı özeti yazar.
struct PageHero<Buttons: View>: View {
    @Environment(ScanViewModel.self) private var model
    let title: String
    let scope: ScanViewModel.Scope
    let summary: MenuSummary
    let hasFDA: Bool
    var unit = "öğe"
    @ViewBuilder let buttons: Buttons

    var body: some View {
        let chosen = model.selection(in: scope)
        SkyHeader(title: title, detail: [
            summary.text,
            summary.hasNumber && summary.count > 0 ? "\(summary.count.formatted(.number.locale(Format.locale))) \(unit)" : nil,
            summary.note(hasFDA: hasFDA),
            chosen.count > 0 ? "\(chosen.count) seçili, \(Format.bytes(chosen.bytes))" : nil,
        ].compactMap { $0 }.joined(separator: " • ")) { buttons }
    }
}

struct AIButton: View {
    @Environment(ScanViewModel.self) private var model
    let scope: ScanViewModel.Scope
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label("AI ile iyileştir", systemImage: "sparkles").lineLimit(1).fixedSize() }
            .buttonStyle(SoftButtonStyle()).disabled(model.aiRunning)
            .help(model.aiUnavailableReason(single: false, scope: scope) ?? "Belirsiz öğeleri AI ile değerlendir")
    }
}

struct EmptyState<Action: View>: View {
    let symbol: String, title: String, message: String
    @ViewBuilder let action: Action

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .regular)).foregroundStyle(Theme.accent)
                .frame(width: 84, height: 84).background(Theme.cardHover, in: Circle())
            Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.textPrimary)
            Text(message).font(.system(size: 14)).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            action.padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
