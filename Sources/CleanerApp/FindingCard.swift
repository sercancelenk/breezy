import SwiftUI
import AppModel
import CleanerCore

/// Bir bulgu: ne olduğu, silinirse ne olacağı ve boyutu.
struct FindingCard: View {
    @Environment(ScanViewModel.self) private var model
    let finding: Finding
    var onAskAI: ((Finding) -> Void)?
    @State private var hovering = false

    private var isOn: Bool { !finding.isBlocked && model.selected.contains(finding.id) }
    private var folder: String { finding.url.lastPathComponent }

    var body: some View {
        let name = AppNames.name(folder)
        HStack(alignment: .top, spacing: 12) {
            Button { model.toggle(finding) } label: { CheckCircle(on: isOn, locked: finding.isBlocked) }
                .buttonStyle(.plain).disabled(finding.isBlocked).padding(.top, 5)
                .accessibilityLabel("\(name ?? folder), \(Format.bytes(finding.size))")
                .accessibilityValue(finding.isBlocked ? "Korunuyor" : isOn ? "Seçili" : "Seçili değil")

            Image(systemName: finding.category.symbol)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .background(Theme.cardHover, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(name ?? folder).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Text(((name == nil ? finding.url.deletingLastPathComponent() : finding.url).path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1).truncationMode(.middle)
                }
                Text(finding.reason).font(.system(size: 12.5)).foregroundStyle(Theme.textPrimary).lineLimit(2)
                if !finding.impact.note.isEmpty {
                    Text("\(Text("Silersen: ").bold().foregroundStyle(finding.impact.isSevere ? Theme.danger : Theme.textPrimary))\(Text(finding.impact.note).foregroundStyle(Theme.textSecondary))")
                        .font(.system(size: 12.5)).lineLimit(3)
                }
                if let why = finding.verdict.reason {
                    Text(why).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.textPrimary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                Text(Format.bytes(finding.size)).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(Theme.textPrimary)
                ImpactPill(impact: finding.impact)
                if let ask = onAskAI {
                    Button { ask(finding) } label: { Label("AI'a sor", systemImage: "sparkles") }
                        .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.accent)
                        .disabled(model.aiRunning)
                        .help("Bu öğe için AI görüşü al (önce gönderilecek metni görürsün)")
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .card(highlighted: hovering)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.accent.opacity(isOn ? 0.7 : 0), lineWidth: 1.5))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture { model.toggle(finding) }
        .contextMenu {
            Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting([finding.url]) }
        }
    }
}

/// "com.google.Chrome" yerine "Google Chrome": adı macOS söyler, hiçbir dosya açılmaz.
@MainActor enum AppNames {
    private static var known: [String: String?] = [:]

    /// Kurulu bir uygulamanın kimliği değilse nil.
    static func name(_ folder: String) -> String? {
        guard folder.split(separator: ".").count >= 3 else { return nil }
        if let hit = known[folder] { return hit }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: folder).map { url in
            let shown = FileManager.default.displayName(atPath: url.path)
            return shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
        }
        known[folder] = .some(name)
        return name
    }
}
