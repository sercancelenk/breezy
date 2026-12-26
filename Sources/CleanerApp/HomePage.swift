import SwiftUI
import AppModel
import CleanerCore
import DiskMonitor
import RunningApps

/// Ana sayfa: diskin manzarası, şimdi yapılacak tek şey, tarama kısayolları ve kutular.
struct HomePage<Banners: View>: View {
    @Environment(ScanViewModel.self) private var model
    @Environment(AppsMonitor.self) private var apps
    let hasFDA: Bool
    let show: (SidebarFilter) -> Void
    /// Yalnızca güvenli öğelerle onay ekranını açar.
    let clean: () -> Void
    @ViewBuilder let banners: Banners
    /// Son temizlikten hâlâ Çöp Kutusu'nda duran var mı; nil: henüz bakılmadı.
    @State private var isInTrash: Bool?

    private var busy: Bool { model.phase == .scanning || model.phase == .cleaning || !model.scanningCategories.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            scene
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    banners
                    shortcuts
                    HStack(alignment: .top, spacing: 14) {
                        folders
                        undecided
                        VStack(spacing: 14) { lastCleaning; status }
                    }
                }
                .padding(.horizontal, Metrics.margin).padding(.top, 14).padding(.bottom, 24)
            }
        }
        .task(id: [model.history.first?.id.uuidString ?? "", "\(model.trash?.bytes ?? -1)"]) {
            isInTrash = model.history.first?.items.contains(where: \.isInTrash)
        }
    }

    // MARK: Manzara

    private var scene: some View {
        let message = HomeMessage(model)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(DiskText.free(model.disk)).font(.system(size: 50, weight: .light)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                    Text(model.disk == nil ? "Disk durumu şu an okunamıyor; bu, diskin dolu olduğu anlamına gelmez." : message.headline)
                        .font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 8) {
                        if let a = message.secondary { button(a).buttonStyle(SoftButtonStyle()) }
                        if let a = message.primary { button(a).buttonStyle(PrimaryButtonStyle()).keyboardShortcut(a == .scan ? .defaultAction : nil) }
                    }
                    Text(message.detail).font(.system(size: 13)).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 330, alignment: .trailing)
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, Metrics.margin).padding(.top, 28).padding(.bottom, 14)
            if !model.diskParts.isEmpty { LandscapeView(parts: model.diskParts, action: page) }
        }
        .background(alignment: .topLeading) { sun }
        .underSky()
    }

    private var sun: some View {
        Circle().fill(Ufuk.sun.color).opacity(0.85).frame(width: 60, height: 60)
            .frame(maxWidth: .infinity, alignment: .center).padding(.top, 130).accessibilityHidden(true)
    }

    /// Manzaranın bir parçasına basınca açılan yer.
    private func page(_ kind: DiskPart.Kind) -> (() -> Void)? {
        switch kind {
        case .files: return { show(.large) }
        case .decide, .safe, .cleanable: return { show(.cleanable) }
        case .trash: return { Self.openTrash() }
        case .system, .used, .purgeable, .free: return nil
        }
    }

    static func openTrash() {
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
    }

    @ViewBuilder private func button(_ action: HomeMessage.Action) -> some View {
        switch action {
        case .scan: Button(model.summary(.overview).scannedAt == nil ? "Taramayı başlat" : "Yeniden tara") { model.startScan() }.disabled(busy)
        case .cancel: Button("İptal") { model.cancelScan() }
        case .clean:
            Button("Güvenle temizle… \(Format.bytes(model.recommendedBytes))", action: clean).disabled(!model.canClean)
                .help("Önce ne taşınacağını gösterir; onaylamadan hiçbir şey taşınmaz")
        case .review: Button("Listeyi aç") { show(.cleanable) }
        case .openTrash: Button("Çöp Kutusu'nu aç", action: Self.openTrash)
        case .history: Button("Geri al") { show(.history) }
        }
    }

    // MARK: Tarama kısayolları

    private static var developer: [FindingCategory] { [.xcode, .devArtifact, .devCache, .homebrew] }

    private var shortcuts: some View {
        let all = model.summary(.overview)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Tara").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textPrimary).accessibilityAddTraits(.isHeader)
                Text(all.state == .scanning ? "Şu an sürüyor" : all.scannedAt.map { "Son tarama: \(Format.ago($0))" } ?? "Henüz tarama yok")
                    .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
            }
            HStack(spacing: 10) {
                tile("Her şeyi tara", "arrow.clockwise", all, help: "Bütün kategorileri, ardından ev klasörünü tarar") { model.startScan() }
                tile("Önbellekler", FindingCategory.cache.symbol, model.summary(.category(.cache)), help: "Yalnızca uygulama önbelleklerini tarar") {
                    model.startScan(of: [.cache])
                }
                tile("Geliştirici", FindingCategory.xcode.symbol, model.summary(of: Self.developer),
                     help: "Xcode, derleme çıktıları, paket önbellekleri ve Homebrew'u birlikte tarar") { model.startScan(of: Set(Self.developer)) }
                tile("Büyük dosyalar", FindingCategory.large.symbol, model.summary(.large), help: "Ev klasörünün tamamını ölçer", waits: model.files.isScanning) { model.files.start() }
                tile("İndirilenler", "arrow.down.circle.fill", model.summary(.folder(.downloads)), help: "Ev klasörünün tamamını ölçer", waits: model.files.isScanning) {
                    model.files.start()
                }
            }
        }
    }

    private func tile(_ title: String, _ symbol: String, _ summary: MenuSummary, help: String, waits: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                ZStack(alignment: .leading) {
                    if summary.state == .scanning { ProgressView().controlSize(.small).fixedSize() } else {
                        Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.accent)
                    }
                }
                .frame(height: 20)
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1).minimumScaleFactor(0.85)
                Text(summary.text).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.textSecondary).lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy || waits)
        .help([help, summary.note(hasFDA: hasFDA)].compactMap { $0 }.joined(separator: " • "))
        .accessibilityLabel([title, summary.text, summary.note(hasFDA: hasFDA)].compactMap { $0 }.joined(separator: ", ")).accessibilityHint(help)
    }

    // MARK: Kutular

    private func box<Content: View>(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13.5, weight: .bold)).foregroundStyle(Theme.textPrimary).accessibilityAddTraits(.isHeader)
                if let note { hint(note) }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .card()
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func bar(_ name: String, _ size: String, _ part: Double, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    Text(name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(size).fontWeight(.semibold).monospacedDigit().lineLimit(1).fixedSize()
                }
                .font(.system(size: 12.5)).foregroundStyle(Theme.textPrimary)
                GeometryReader { g in
                    Capsule().fill(Theme.stroke)
                    Capsule().fill(Ufuk.fill(.files).color).frame(width: max(3, g.size.width * min(1, max(0, part))))
                }
                .frame(height: 5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name), \(size)").accessibilityAddTraits(.isButton)
    }

    private var folders: some View {
        let top = model.topFolders, largest = Double(max(1, top.folders.first?.bytes ?? 1))
        let isMeasuring = model.files.isScanning, age = top.measuredAt.map { Format.ago($0) }
        let note = isMeasuring ? age.map { "Yeniden ölçülüyor… Görünen: \($0)" } ?? "Ev klasörü ölçülüyor…" : age.map { "Ölçüm: \($0)" }
        return box("En çok yer kaplayanlar", note: note) {
            if top.folders.isEmpty, !isMeasuring {
                hint("İlk taramadan sonra ev klasöründeki en büyükler burada sıralanır.")
            }
            ForEach(top.folders.prefix(5)) { f in
                bar(Self.name(f), (f.isPartial ? "≥ " : "") + Format.bytes(f.bytes), Double(f.bytes) / largest) {
                    show(UserFolder(rawValue: f.name).map { SidebarFilter.folder($0) } ?? .large)
                }
            }
        }
    }

    /// Finder'da görünen ad.
    static func name(_ f: LastScan.Folder) -> String {
        ["Library": "Kitaplık", "Documents": "Belgeler", "Desktop": "Masaüstü", "Downloads": "İndirilenler", "Movies": "Filmler",
         "Music": "Müzik", "Pictures": "Resimler", "Applications": "Uygulamalar", "Public": "Herkese Açık"][f.name] ?? f.name
    }

    private var undecided: some View {
        let rows = model.undecided, largest = Double(max(1, rows.first?.bytes ?? 1)), all = model.summary(.overview)
        return box("Kararını bekleyenler", note: rows.isEmpty ? nil : "Hiçbiri kendiliğinden seçilmez.") {
            if rows.isEmpty {
                hint(all.state == .scanning ? "Tarama bitince burada sıralanır."
                     : all.scannedAt == nil || all.isSaved ? "Geri gelmeyebilecek ya da emin olmadığımız öğeler, taramadan sonra burada toplanır."
                     : "Karar bekleyen bir öğe yok.")
            }
            ForEach(rows.prefix(5), id: \.category) { r in
                bar(r.category.title, Format.bytes(r.bytes), Double(r.bytes) / largest) { show(.category(r.category)) }
            }
        }
    }

    private var lastCleaning: some View {
        box("Son temizlik") {
            if let r = model.history.first {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(r.items.count) öğe, \(Format.bytes(r.bytes)) taşındı").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    hint(Format.sentence(Format.ago(r.date)) + (isInTrash.map { $0 ? ". Hâlâ Çöp Kutusu'nda." : ". Artık Çöp Kutusu'nda değil." } ?? "."))
                }
                if isInTrash == true { Button("Geri al…") { show(.history) }.buttonStyle(SoftButtonStyle()) }
            } else {
                hint("Henüz yok. Taşıdıkların burada durur ve geri alınabilir.")
            }
        }
    }

    private var status: some View {
        box("Durum") {
            line(hasFDA ? "checkmark.circle.fill" : "lock.fill", hasFDA ? Theme.good : Theme.warning, "Tam Disk Erişimi",
                 hasFDA ? "Açık" : "Kapalı; sonuçlar eksik kalabilir") { hasFDA ? nil : { Self.openPrivacySettings() } }
            if let disk = model.disk {
                let isOver = DiskMonitor.shouldWarn(disk), limit = Int(DiskMonitor.defaultThreshold * 100)
                line(isOver ? "bell.badge.fill" : "bell.fill", isOver ? Theme.warning : Theme.good, "Doluluk %\(disk.percent)",
                     isOver ? "%\(limit) uyarı sınırının üstünde" : "%\(limit) uyarı sınırının altında") { nil }
            }
            line("memorychip", Theme.accent, "\(apps.apps.count) uygulama açık", apps.apps.first.map { "En çok bellek: \($0.name)" } ?? "") { { show(.apps) } }
            line("eye.slash.fill", Theme.good, "Dosyalarının içini açmayız", "Yalnızca ad, yer, boyut ve tarih") { nil }
        }
    }

    static func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    @ViewBuilder private func line(_ symbol: String, _ tint: Color, _ title: String, _ detail: String, action: () -> (() -> Void)?) -> some View {
        let content = HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(tint).frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textSecondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if action() != nil { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textSecondary).accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        if let run = action() { Button(action: run) { content }.buttonStyle(.plain) } else { content }
    }
}
