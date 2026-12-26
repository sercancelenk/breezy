import SwiftUI
import AppModel
import CleanerCore

enum SidebarFilter: Hashable {
    case all
    case category(FindingCategory)
    case folder(UserFolder)
    case large
    case apps
    case history

    var scope: ScanViewModel.Scope? {
        switch self {
        case .all: .smart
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
    @Binding var filter: SidebarFilter
    let hasFDA: Bool
    @State private var showPrivacy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            brand.padding(.top, 30).padding(.bottom, 8)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    row(title: "Genel bakış", symbol: "sparkles", tint: Theme.coral, value: .all, line: DiskText.free(model.disk))

                    header("DOSYALARIM")
                    ForEach(UserFolder.allCases, id: \.self) { f in
                        row(title: f.title, symbol: f.symbol, tint: Theme.blue, value: .folder(f),
                            summary: model.summary(.folder(f)), showsCount: false)
                    }
                    row(title: "Büyük dosyalar", symbol: FindingCategory.large.symbol, tint: FindingCategory.large.tint,
                        value: .large, summary: model.summary(.large))

                    ForEach(Self.groups, id: \.title) { g in
                        header(g.title)
                        ForEach(g.categories, id: \.self) { c in
                            row(title: c.title, symbol: c.symbol, tint: c.tint, value: .category(c),
                                summary: model.summary(.category(c)))
                        }
                    }

                    header("ARAÇLAR")
                    row(title: "Çalışan uygulamalar", symbol: "memorychip", tint: Theme.teal, value: .apps,
                        line: "\(apps.apps.count) uygulama açık")
                    row(title: "Son temizlikler", symbol: "clock.arrow.circlepath", tint: Theme.green, value: .history,
                        line: model.history.isEmpty ? "Henüz yok" : "\(model.history.count) temizlik, geri alabilirsin")
                }
            }

            footer
        }
        .padding(.horizontal, 12).padding(.bottom, 14)
        .frame(width: 296)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar.ignoresSafeArea())
    }

    private static let groups: [(title: String, categories: [FindingCategory])] = [
        ("SİSTEM VE UYGULAMALAR", [.cache, .logs, .installers, .backup]),
        ("GELİŞTİRİCİ", [.xcode, .devArtifact, .devCache, .homebrew]),
    ]

    private func header(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().overlay(.white.opacity(0.15))
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.leading, 12)
        }
        .padding(.top, 12)
    }

    private var brand: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white)
                Image(systemName: "wind").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.aubergine)
            }
            .frame(width: 40, height: 40)
            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text("Breezy").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                Text("Mac'ini ferah tut").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(.leading, 6)
    }

    /// `summary` verilirse satır altı durumdan birini gösterir; verilmezse `line` olduğu gibi yazılır.
    private func row(title: String, symbol: String, tint: Color, value: SidebarFilter,
                     line: String = "", summary: MenuSummary? = nil, showsCount: Bool = true) -> some View {
        let selected = filter == value
        let quiet = summary.map { $0.state == .notScanned } ?? false
        let note = summary?.note(hasFDA: hasFDA)
        return Button { filter = value } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 4) {
                        if summary?.state == .clean { Image(systemName: "checkmark").foregroundStyle(Theme.mint) }
                        if summary?.state == .partial { Image(systemName: "lock.fill").foregroundStyle(Theme.amber) }
                        Text([summary?.text ?? line, note].compactMap { $0 }.joined(separator: " • ")).lineLimit(1)
                    }
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                    .opacity(summary?.state == .scanning ? 0.6 : 1)
                }
                Spacer(minLength: 4)
                if summary?.state == .scanning {
                    ProgressView().controlSize(.small).tint(.white)
                } else if let summary, showsCount, summary.hasNumber, summary.count > 0 {
                    Text("\(summary.count)")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color(hex: 0xCD2553), in: Capsule())
                }
            }
            .foregroundStyle(.white.opacity(quiet && !selected ? 0.6 : 1))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(selected ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help([title, summary?.text ?? line, note].compactMap { $0 }.joined(separator: " • "))
        .animation(.easeOut(duration: 0.15), value: selected)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { showPrivacy = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").font(.system(size: 12)).foregroundStyle(Theme.mint)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Verilerin bu Mac'ten çıkmaz").font(.system(size: 12, weight: .semibold))
                        Text("Dosyalarının içeriği okunmaz").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showPrivacy) { PrivacySheet() }
            HStack(spacing: 8) {
                Circle().fill(hasFDA ? Theme.mint : Theme.amber).frame(width: 8, height: 8)
                Text(hasFDA ? "Tam Disk Erişimi açık" : "Tam Disk Erişimi gerekli")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
            }
            .padding(.leading, 6)
            SettingsLink {
                Label("Ayarlar", systemImage: "gearshape.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(.white.opacity(0.12), in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
    }
}

extension UserFolder {
    var symbol: String {
        switch self {
        case .documents: "doc.fill"
        case .desktop: "menubar.dock.rectangle"
        case .downloads: "arrow.down.circle.fill"
        }
    }
}
