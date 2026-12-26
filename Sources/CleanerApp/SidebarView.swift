import SwiftUI
import AppModel
import CleanerCore

enum SidebarFilter: Hashable {
    case home
    /// Bütün kategorilerin bulguları tek listede.
    case cleanable
    case category(FindingCategory)
    case folder(UserFolder)
    case large
    case apps
    case history

    var scope: ScanViewModel.Scope? {
        switch self {
        case .home, .cleanable: .smart
        case .category(let c): .category(c)
        case .folder(let f): .files(f)
        case .large: .files(nil)
        case .apps, .history: nil
        }
    }
}

struct SidebarView: View {
    @Environment(ScanViewModel.self) private var model
    @Environment(AppsMonitor.self) private var apps
    @Environment(\.isFullScreen) private var isFullScreen
    @Binding var filter: SidebarFilter
    let hasFDA: Bool
    @State private var showPrivacy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brand.padding(.top, isFullScreen ? 16 : 42).padding(.bottom, 10)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 1) {
                    row("Ana sayfa", "house", .home)

                    header("Dosyalarım")
                    ForEach(UserFolder.allCases, id: \.self) { f in
                        row(f.title, f.symbol, .folder(f), summary: model.summary(.folder(f)))
                    }
                    row("Büyük dosyalar", FindingCategory.large.symbol, .large, summary: model.summary(.large))

                    header("Temizlenebilir")
                    row("Hepsi", "sparkles", .cleanable, summary: model.summary(.overview))
                    ForEach(FindingCategory.allCases.filter(\.isCleanable), id: \.self) { c in
                        row(c.shortTitle, c.symbol, .category(c), summary: model.summary(.category(c)))
                    }

                    header("Araçlar")
                    row(FindingCategory.backup.title, FindingCategory.backup.symbol, .category(.backup), summary: model.summary(.category(.backup)))
                    row("Çalışan uygulamalar", "memorychip", .apps, value: "\(apps.apps.count)")
                    row("Son temizlikler", "clock.arrow.circlepath", .history, value: model.history.isEmpty ? "" : "\(model.history.count)")
                }
                .padding(.bottom, 8)
            }

            footer
        }
        .padding(.horizontal, 8).padding(.bottom, 12)
        .frame(width: Metrics.sidebar - 10)
        .frame(maxHeight: .infinity)
        .background(Theme.card.opacity(0.74), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.stroke.opacity(0.8), lineWidth: 1))
        .padding(.leading, 10).padding(.vertical, 10)
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textSecondary)
            .padding(.leading, 10).padding(.top, 9).padding(.bottom, 3)
            .accessibilityAddTraits(.isHeader)
    }

    private var brand: some View {
        HStack(spacing: 10) {
            BreezyMark().frame(width: 30, height: 30)
            Text("Breezy").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.textPrimary)
        }
        .padding(.leading, 10)
        .accessibilityElement(children: .combine)
    }

    /// `summary` verilirse sağda boyutu ya da durumu, verilmezse `value` yazar.
    private func row(_ title: String, _ symbol: String, _ value: SidebarFilter, summary: MenuSummary? = nil, value text: String = "") -> some View {
        let selected = filter == value
        let note = summary?.note(hasFDA: hasFDA)
        return Button { filter = value } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12.5, weight: .medium)).frame(width: 18)
                    .foregroundStyle(selected ? Theme.onAccent : Theme.accent)
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 2)
                if summary?.state == .scanning {
                    ProgressView().controlSize(.mini).fixedSize().frame(width: 16, height: 16)
                } else {
                    HStack(spacing: 3) {
                        if summary?.state == .partial { Image(systemName: "lock.fill").font(.system(size: 9)) }
                        Text(summary?.shortText ?? text).monospacedDigit().lineLimit(1).fixedSize()
                    }
                    .font(.system(size: 12)).foregroundStyle(selected ? Theme.onAccent : Theme.textSecondary)
                }
            }
            .foregroundStyle(selected ? Theme.onAccent : Theme.textPrimary)
            .padding(.horizontal, 9).frame(height: 27)
            .background(selected ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help([title, summary?.text ?? text, note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • "))
        .accessibilityLabel([title, summary?.text ?? text, note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().overlay(Theme.stroke)
            Button { showPrivacy = true } label: {
                Label {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Verilerin bu Mac'ten çıkmaz").foregroundStyle(Theme.textPrimary)
                        Text("Dosyalarının içeriği okunmaz")
                    }
                } icon: { Image(systemName: "lock.fill").foregroundStyle(Theme.good) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showPrivacy) { PrivacySheet() }
            SettingsLink {
                Label("Ayarlar", systemImage: "gearshape").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 10)
    }
}

/// Breezy'nin işareti: güneş, kumsal ve deniz.
struct BreezyMark: View {
    var body: some View {
        Canvas { context, size in
            let s = size.width
            context.clip(to: Path(roundedRect: CGRect(x: 0, y: 0, width: s, height: s), cornerRadius: s * 0.27, style: .continuous))
            context.fill(Path(CGRect(x: 0, y: 0, width: s, height: s)), with: .color(Color(hex: 0x8ECBEE)))
            context.fill(Path(ellipseIn: CGRect(x: s * 0.56, y: s * 0.19, width: s * 0.26, height: s * 0.26)), with: .color(Color(hex: 0xFFF8DF)))
            context.fill(Self.wave(s, 0.62, 0.075, 5.2, 0.4), with: .color(Color(hex: 0xF3BD4E)))
            context.fill(Self.wave(s, 0.79, 0.045, 6.4, 1.9), with: .color(Color(hex: 0x0A5A94)))
        }
        .accessibilityHidden(true)
    }

    private static func wave(_ s: CGFloat, _ level: CGFloat, _ height: CGFloat, _ speed: CGFloat, _ start: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: s))
        for i in 0...40 {
            let u = CGFloat(i) / 40
            path.addLine(to: CGPoint(x: s * u, y: s * (level - height * sin(u * speed + start))))
        }
        path.addLine(to: CGPoint(x: s, y: s))
        path.closeSubpath()
        return path
    }
}

extension FindingCategory {
    /// Menüde sığan ad.
    var shortTitle: String {
        switch self {
        case .cache: "Önbellekler"
        case .logs: "Loglar"
        case .homebrew: "Homebrew"
        case .devCache: "Paket önbellekleri"
        default: title
        }
    }
}

extension UserFolder {
    var symbol: String {
        switch self {
        case .documents: "doc"
        case .desktop: "menubar.dock.rectangle"
        case .downloads: "arrow.down.circle"
        }
    }
}
