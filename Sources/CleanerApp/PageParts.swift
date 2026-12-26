import SwiftUI
import AppModel
import CleanerCore

/// Sayfa başlığı; menü satırıyla aynı özeti yazar.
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
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Theme.aurora)
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                    Text(summary.text)
                        .font(.system(size: 40, weight: .heavy)).monospacedDigit().foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text([summary.count > 0 ? "\(summary.count.formatted(.number.locale(Format.locale))) \(unit)" : nil, summary.note(hasFDA: hasFDA),
                          chosen.count > 0 ? "\(chosen.count) seçili, \(Format.bytes(chosen.bytes))" : nil]
                        .compactMap { $0 }.joined(separator: " • "))
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 8) { buttons }
            }
            .padding(.horizontal, 26)
        }
        .frame(height: 150)
        .shadow(color: Theme.aubergine.opacity(0.35), radius: 22, y: 10)
    }
}

struct AIButton: View {
    @Environment(ScanViewModel.self) private var model
    let scope: ScanViewModel.Scope
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label("AI ile iyileştir", systemImage: "sparkles").lineLimit(1).fixedSize() }
            .buttonStyle(GlassButtonStyle()).disabled(model.aiRunning)
            .help(model.aiUnavailableReason(single: false, scope: scope) ?? "Belirsiz öğeleri AI ile değerlendir")
    }
}

struct EmptyState<Action: View>: View {
    let symbol: String, title: String, message: String
    @ViewBuilder let action: Action

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 92, height: 92).background(Theme.aurora, in: Circle())
                .shadow(color: Theme.aubergine.opacity(0.4), radius: 18, y: 6)
            Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.textPrimary)
            Text(message).font(.system(size: 14)).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            action.padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
