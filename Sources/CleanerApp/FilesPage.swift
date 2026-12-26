import SwiftUI
import AppModel
import CleanerCore
import DiskScanner

/// Belgeler, Masaüstü, İndirilenler ve büyük dosyalar: klasörü tek satırda sil ya da açıp içinden seç.
struct FilesPage<Banners: View>: View {
    @Environment(ScanViewModel.self) private var model
    /// nil: bütün ev klasörü.
    let folder: UserFolder?
    let hasFDA: Bool
    let askAI: (Finding?) -> Void
    @ViewBuilder let banners: Banners

    @State private var isSwitched = false
    @State var expanded: Set<String> = []

    private var files: HomeFiles { model.files }
    private var scope: ScanViewModel.Scope { .files(folder) }
    /// Büyük dosyalar sayfası önce listeyi, klasör sayfaları önce ağacı gösterir.
    private var isList: Bool { (folder == nil) != isSwitched }

    private var threshold: String {
        let mb = model.settings.largeItemThresholdMB
        return mb >= 1024 ? "\(mb / 1024) GB" : "\(mb) MB"
    }

    private var rows: [FileRow] {
        guard isList else { return files.rows(under: folder, expanded: expanded) }
        return files.rows(folder.map { files.untouched(in: $0) } ?? model.largeNodes, expanded: expanded)
    }

    var body: some View {
        VStack(spacing: 0) {
            hero
            banners
            content
        }
        .onChange(of: model.settings.largeItemThresholdMB) { model.saveSettings() }
    }

    private var hero: some View {
        PageHero(title: folder?.title ?? "Büyük dosyalar • \(threshold) ve üzeri", scope: scope,
                 summary: model.summary(folder.map(MenuItem.folder) ?? .large), hasFDA: hasFDA,
                 unit: folder == nil ? "öğe" : "dosya") {
            if files.isScanning {
                Button { files.cancel() } label: { Label("İptal", systemImage: "xmark").lineLimit(1).fixedSize() }
                    .buttonStyle(SoftButtonStyle())
            } else {
                Button { files.start() } label: {
                    Label(files.tree == nil ? "Taramayı başlat" : "Yeniden tara", systemImage: "arrow.clockwise").lineLimit(1).fixedSize()
                }
                .buttonStyle(SoftButtonStyle()).disabled(model.phase == .cleaning)
            }
            Group {
                if folder == nil {
                    Menu {
                        Picker("Eşik", selection: Bindable(model).settings.largeItemThresholdMB) {
                            Text("100 MB").tag(100); Text("500 MB").tag(500)
                            Text("1 GB").tag(1024); Text("5 GB").tag(5120)
                        }
                    } label: { Label("Eşik: \(threshold)", systemImage: "slider.horizontal.3").lineLimit(1).fixedSize() }
                        .menuStyle(.button).buttonStyle(SoftButtonStyle()).fixedSize()
                }
                AIButton(scope: scope) { askAI(nil) }
            }
        }
    }

    private var modePicker: some View {
        HStack(spacing: 12) {
            Picker("Görünüm", selection: $isSwitched) {
                Text(folder == nil ? "En büyükler" : "Klasörler").tag(false)
                Text(folder.map { $0 == .downloads ? "90 günden eski" : "1 yıldır değişmemiş" } ?? "Klasörler").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Text("Hiçbiri kendiliğinden seçilmez. Klasörü seçersen içindekiler de gider.")
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            Spacer()
            if files.isScanning {
                ProgressView().controlSize(.small)
                Text("Ölçülüyor…").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.horizontal, 28).padding(.top, 14)
    }

    @ViewBuilder private var content: some View {
        if model.phase == .cleaning {
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text("Çöp Kutusu'na taşınıyor…").font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if files.tree == nil {
            let last = model.summary(folder.map(MenuItem.folder) ?? .large)
            EmptyState(symbol: "folder", title: last.isSaved ? "Son ölçümde \(last.text)" : "Henüz taranmadı",
                       message: last.isSaved ? "İçindekileri görmek ve temizlemek için yeniden tara." : "Klasörlerinin gerçek boyutunu ölçer; en çok yer kaplayan en üstte gelir.") {
                Button("Taramayı başlat") { files.start() }.buttonStyle(PrimaryButtonStyle())
            }
        } else {
            let rows = rows
            modePicker
            if rows.isEmpty {
                if !files.isScanning, (files.root(folder)?.unreadable ?? 0) > 0, folder != nil {
                    EmptyState(symbol: "lock.fill", title: "Bu klasörü okuyamıyoruz",
                               message: "Sistem Ayarları → Gizlilik ve Güvenlik → Tam Disk Erişimi'nden Breezy'ye izin verip yeniden tara.") { EmptyView() }
                } else {
                EmptyState(symbol: files.isScanning ? "hourglass" : "checkmark.circle.fill",
                           title: files.isScanning ? "Ölçülüyor…" : "Burada büyük bir şey yok",
                           message: files.isScanning ? "Klasörler bittikçe buraya düşer." : emptyMessage) { EmptyView() }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(rows) { row in
                            FileRowView(row: row, showsPlace: isList && row.depth == 0, largest: rows[0].bytes,
                                        isExpanded: expanded.contains(row.id), askAI: askAI) {
                                if expanded.remove(row.id) == nil { expanded.insert(row.id) }
                            }
                        }
                    }
                    .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 130)
                }
            }
        }
    }

    private var emptyMessage: String {
        guard let folder else { return "\(threshold) ve üzeri seçilebilir bir dosya ya da klasör bulunamadı." }
        return isList ? folder == .downloads ? "90 günden eski büyük bir öğe yok." : "\(folder.oldAfterDays) gündür değişmemiş büyük bir öğe yok." : "Bu klasör boş."
    }
}

extension FileRow {
    var bytes: Int64 {
        switch content {
        case .node(let n): n.bytes
        case .rest(_, let b): b
        }
    }
}

struct FileRowView: View {
    @Environment(ScanViewModel.self) private var model
    let row: FileRow
    let showsPlace: Bool
    let largest: Int64
    let isExpanded: Bool
    let askAI: (Finding?) -> Void
    let onExpand: () -> Void
    @State private var hovering = false

    var body: some View {
        switch row.content {
        case .node(let node): nodeRow(node)
        case .rest(let count, let bytes):
            line {
                Color.clear.frame(width: 24)
                Text("diğer \(count.formatted(.number.locale(Format.locale))) öğe").font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
            } trailing: {
                Text(Format.bytes(bytes)).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func nodeRow(_ node: FolderNode) -> some View {
        let state = model.files.selection.state(node.path), blocked = model.files.blockReason(node)
        let isOn = state == .on || state == .included
        return line(highlighted: hovering || state == .on) {
            Button { model.files.toggle(node) } label: {
                CheckCircle(on: isOn && blocked == nil, locked: blocked != nil, mixed: state == .mixed).opacity(state == .included ? 0.45 : 1)
            }
            .buttonStyle(.plain).disabled(blocked != nil || state == .included)
            .accessibilityLabel("\(node.name) öğesini seç")
            Button { if canOpen(node) { onExpand() } } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textSecondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0)).opacity(canOpen(node) ? 1 : 0).frame(width: 12)
                    Image(systemName: symbol(node)).font(.system(size: 15)).foregroundStyle(node.kind == .file ? Theme.textSecondary : Theme.accent)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(node.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                            .lineLimit(1).truncationMode(.middle)
                        Text(detail(node, state, blocked)).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } trailing: {
            GeometryReader { g in
                Capsule().fill(Theme.stroke.opacity(0.6))
                Capsule().fill(Ufuk.fill(.files).color)
                    .frame(width: max(3, g.size.width * CGFloat(node.bytes) / CGFloat(max(1, largest))))
            }
            .frame(width: 90, height: 5)
            Text((node.unreadable > 0 ? "En az " : "") + Format.bytes(node.bytes))
                .font(.system(size: 13.5, weight: .bold)).monospacedDigit().foregroundStyle(Theme.textPrimary)
                .frame(minWidth: 78, alignment: .trailing)
        }
        .onHover { hovering = $0 }
        .help(blocked ?? node.path)
        .contextMenu {
            Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
            Button("AI'a sor") { askAI(model.files.finding(node)) }.disabled(blocked != nil)
        }
    }

    private func canOpen(_ node: FolderNode) -> Bool { node.kind == .folder && (!node.children.isEmpty || node.restCount > 0) }

    private func line<Leading: View, Trailing: View>(highlighted: Bool = false, @ViewBuilder leading: () -> Leading,
                                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) { leading(); Spacer(minLength: 0); trailing() }
            .padding(.leading, 12 + CGFloat(row.depth) * 24).padding(.trailing, 14).padding(.vertical, 7)
            .background(highlighted ? Theme.cardHover : Theme.card, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func symbol(_ node: FolderNode) -> String {
        switch node.kind {
        case .file: "doc.fill"
        case .folder: "folder.fill"
        case .whole: "shippingbox.fill"
        }
    }

    private func detail(_ node: FolderNode, _ state: PathSelection.State, _ blocked: String?) -> String {
        if let blocked { return blocked }
        if state == .included { return "Seçtiğin klasöre dahil" }
        return [showsPlace ? (node.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath : nil,
                node.kind == .file ? nil : "\(node.files.formatted(.number.locale(Format.locale))) dosya",
                node.newest.map { "son değişiklik \($0.formatted(.relative(presentation: .named).locale(Format.locale)))" },
                node.cloudBytes > 0 ? "ayrıca iCloud'da \(Format.bytes(node.cloudBytes))" : nil]
            .compactMap { $0 }.joined(separator: " • ")
    }
}
