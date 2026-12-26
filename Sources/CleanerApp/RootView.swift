import SwiftUI
import AppModel
import AI
import Cleaning
import CleanerCore

private struct Confirmation: Identifiable {
    let id = UUID()
    let items: [Finding]
}

struct RootView: View {
    @Environment(ScanViewModel.self) private var model
    @Environment(AppsMonitor.self) private var apps
    @State var filter: SidebarFilter = .home
    @State private var confirming: Confirmation?
    @State private var aiPrompt: AIPrompt?
    @State private var aiNotice: String?
    @State private var hasFDA = true
    @State private var showFailures = false

    private var scope: ScanViewModel.Scope { filter.scope ?? .smart }
    private var visible: [Finding] { model.findings(in: scope) }

    private var showComposer: Bool {
        (model.phase == .ready || model.phase == .done) && !visible.isEmpty && filter != .home
    }

    private var busy: Bool {
        model.phase == .scanning || model.phase == .cleaning || !model.scanningCategories.isEmpty
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.canvas
            page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.leading, Metrics.sidebar)
            SidebarView(filter: $filter, hasFDA: hasFDA)
        }
        // Gökyüzü başlık çubuğunun altında da sürsün; içerik boşluklarını kendisi bırakır.
        .ignoresSafeArea(.container, edges: .top)
        .sheet(item: $confirming) { ConfirmSheet(items: $0.items) }
        .sheet(item: $aiPrompt) { AIPreviewSheet(prompt: $0) }
        .alert("AI kullanılamıyor", isPresented: Binding(get: { aiNotice != nil }, set: { if !$0 { aiNotice = nil } })) {
            Button("Ayarları aç") { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
            Button("Tamam", role: .cancel) {}
        } message: { Text(aiNotice ?? "") }
        .task {
            // Pencere açıkken disk ve uygulama sayısı canlı kalır.
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
        .animation(.easeOut(duration: 0.2), value: model.phase)
    }

    @ViewBuilder private var page: some View {
        ZStack(alignment: .bottom) {
            switch filter {
            case .home:
                HomePage(hasFDA: hasFDA, open: { filter = $0 }, clean: cleanSafely) { banners }
            case .apps: RunningAppsView()
            case .history: HistoryPage()
            case .folder, .large:
                if case .files(let folder) = scope {
                    FilesPage(folder: folder, hasFDA: hasFDA, askAI: askAI) { banners.padding(.horizontal, 24) }.id(folder)
                    composer.padding(.horizontal, 24).padding(.bottom, 18)
                }
            case .cleanable, .category:
                VStack(spacing: 0) {
                    hero
                    banners.padding(.horizontal, 24)
                    content
                }
                if showComposer { composer.padding(.horizontal, 24).padding(.bottom, 18) }
            }
        }
    }

    /// Ana sayfadaki tek düğme: seçimi güvenli olanlarla değiştirir ve onay ekranını açar. Onaylanmadan hiçbir şey taşınmaz.
    private func cleanSafely() {
        model.selectRecommended()
        let items = model.chosen()
        if !items.isEmpty { confirming = Confirmation(items: items) }
    }

    private func refresh() async {
        apps.refresh()
        await model.refreshDisk()
        hasFDA = ScanViewModel.hasFullDiskAccess(home: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// Profil yoksa/kapalıysa nedenini söyler; uygunsa önizleme penceresini açar.
    private func askAI(_ finding: Finding?) {
        if let reason = model.aiUnavailableReason(single: finding != nil, scope: scope) { aiNotice = reason; return }
        aiPrompt = finding.flatMap { model.aiPrompt(for: $0) } ?? model.aiPrompt(in: scope)
    }

    // MARK: Başlık

    @ViewBuilder private var hero: some View {
        if case .category(let c) = filter {
            PageHero(title: c.title, scope: scope, summary: model.summary(.category(c)), hasFDA: hasFDA) {
                Button { model.startCategoryScan(c) } label: {
                    Label("Bu kategoriyi tara", systemImage: "magnifyingglass").lineLimit(1).fixedSize()
                }
                .buttonStyle(SoftButtonStyle()).disabled(busy)
                .help("Yalnızca “\(c.title)” kategorisini tarar; diğer sonuçlar korunur")
                AIButton(scope: scope) { askAI(nil) }
            }
        } else {
            PageHero(title: "Temizlenebilir", scope: scope, summary: model.summary(.overview), hasFDA: hasFDA) {
                Button { model.startScan() } label: {
                    Label(model.phase == .idle ? "Taramayı başlat" : "Yeniden tara", systemImage: "arrow.clockwise").lineLimit(1).fixedSize()
                }
                .buttonStyle(SoftButtonStyle()).disabled(busy)
                AIButton(scope: scope) { askAI(nil) }
            }
        }
    }

    // MARK: Bantlar

    @ViewBuilder private var banners: some View {
        VStack(spacing: 6) {
            if let notice = model.settingsNotice {
                banner(icon: "gearshape.fill", tint: Theme.warning, text: notice) {
                    Button("Tamam") { model.acknowledgeSettingsNotice() }.buttonStyle(SoftButtonStyle())
                }
            }
            if !hasFDA {
                banner(icon: "lock.shield.fill", tint: Theme.warning,
                       text: "Tam Disk Erişimi verilmedi; bazı klasörler taranamayabilir. " + Promise.line) {
                    Button("Ayarları aç") { HomePage<EmptyView>.openPrivacySettings() }.buttonStyle(SoftButtonStyle())
                }
            }
            if !model.scanningCategories.isEmpty {
                let names = FindingCategory.allCases.filter(model.scanningCategories.contains).map(\.title)
                banner(icon: "magnifyingglass", tint: Theme.accent, text: "\(names.joined(separator: ", ")) taranıyor…") {
                    ProgressView().controlSize(.small).fixedSize()
                    Button("İptal") { model.cancelCategoryScan() }.buttonStyle(SoftButtonStyle())
                }
            }
            if filter == .cleanable, !visible.isEmpty, model.summary(.overview).isSaved {
                banner(icon: "clock", tint: Theme.accent, text: "Bazı kategoriler bu açılışta taranmadı; toplamda önceki taramadaki boyutlarıyla duruyorlar.") {
                    Button("Yeniden tara") { model.startScan() }.buttonStyle(SoftButtonStyle()).disabled(busy)
                }
            }
            if !model.settings.aiEnabled, model.settings.activeProfile != nil {
                banner(icon: "sparkles", tint: Theme.accent, text: "AI profilin hazır ama AI desteği kapalı.") {
                    Button("AI'yı aç") { model.settings.aiEnabled = true; model.saveSettings() }
                        .buttonStyle(SoftButtonStyle())
                }
            }
            if let status = model.aiStatus {
                banner(icon: "sparkles", tint: Theme.accent, text: status) { EmptyView() }
            }
            // Ana sayfa sonucu manzaranın üstünde söyler; burada yalnızca yerinde kalanlar için durur.
            if model.phase == .done, let r = model.report, filter != .home || !r.failures.isEmpty || r.trashed.isEmpty {
                banner(icon: r.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                       tint: r.failures.isEmpty ? Theme.good : Theme.warning, text: Self.outcome(r)) {
                    if !r.failures.isEmpty {
                        Button("Nedenleri gör") { showFailures = true }.buttonStyle(SoftButtonStyle())
                            .popover(isPresented: $showFailures) { FailureList(failures: r.failures) }
                    }
                    if !r.trashed.isEmpty {
                        Button("Geri al") { filter = .history }.buttonStyle(SoftButtonStyle())
                        Button("Çöp Kutusu'nu aç") { HomePage<EmptyView>.openTrash() }.buttonStyle(SoftButtonStyle())
                    }
                }
            }
            if let gain = model.gain {
                banner(icon: "sparkles", tint: Theme.good, text: Self.text(gain)) {
                    Button("Tamam") { model.dismissGain() }.buttonStyle(SoftButtonStyle())
                }
            }
        }
        .padding(.top, filter == .home ? 0 : 12)
    }

    private static func outcome(_ r: CleanReport) -> String {
        let moved = r.trashed.isEmpty ? "Hiçbir öğe taşınmadı."
            : "\(r.trashed.count) öğe (\(Format.bytes(r.reclaimedBytes))) Çöp Kutusu'nda. Boşaltınca yer açılır."
        return r.failures.isEmpty ? moved : moved + " \(r.failures.count) öğe yerinde kaldı."
    }

    static func text(_ g: SpaceGain) -> String {
        g.after > g.before
            ? "Çöp Kutusu boşaldı: boş alan \(Format.bytes(g.before)) iken \(Format.bytes(g.after)) oldu."
            : "Çöp Kutusu boşaldı ama boş alan henüz artmadı; macOS bu alanı bir süre yedek için tutabilir."
    }

    private func banner<Trailing: View>(icon: String, tint: Color, text: String,
                                        @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(tint).font(.system(size: 16, weight: .semibold))
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.textPrimary)
            Spacer()
            trailing()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: İçerik

    private var summary: MenuSummary {
        if case .category(let c) = filter { return model.summary(.category(c)) }
        return model.summary(.overview)
    }

    private var isScanningPage: Bool {
        if case .category(let c) = filter, model.scanningCategories.contains(c) { return true }
        return false
    }

    @ViewBuilder private var scanButton: some View {
        if case .category(let c) = filter {
            Button("“\(c.title)” kategorisini tara") { model.startCategoryScan(c) }.buttonStyle(PrimaryButtonStyle()).disabled(busy)
        } else {
            Button("Taramayı başlat") { model.startScan() }.buttonStyle(PrimaryButtonStyle()).disabled(busy)
        }
    }

    @ViewBuilder private var content: some View {
        if model.phase == .scanning || model.phase == .cleaning || (isScanningPage && visible.isEmpty) {
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text(model.phase == .cleaning ? "Çöp Kutusu'na taşınıyor…" : "Taranıyor…")
                    .font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                if model.phase == .scanning {
                    Button("İptal") { model.cancelScan() }.buttonStyle(SoftButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visible.isEmpty, summary.isSaved {
            EmptyState(symbol: "clock", title: summary.state == .clean ? "Son taramada temizdi" : "Son taramada \(summary.text)",
                       message: "\(summary.age.map { "Bu sonuç önceki açılıştan: \($0). " } ?? "")Listeyi görmek ve temizlemek için yeniden tara.") { scanButton }
        } else if visible.isEmpty, summary.state == .notScanned {
            EmptyState(symbol: "magnifyingglass", title: "Henüz taranmadı",
                       message: "Gereksiz dosyaları bulmak için taramayı başlat.\n" + Promise.line) { scanButton }
        } else if visible.isEmpty {
            EmptyState(symbol: "checkmark", title: "Temiz", message: "Burada önerilecek bir şey bulunamadı.") {
                if case .category(let c) = filter {
                    Button("Sadece “\(c.title)” kategorisini tara") { model.startCategoryScan(c) }
                        .buttonStyle(SoftButtonStyle()).disabled(busy)
                }
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    if filter == .cleanable { categoryPills }
                    section("Önerilir", "Güvenli olduğu bilinen ve geri gelen öğeler.") { $0 == .recommended }
                    section("Sen karar ver", "Hiçbiri kendiliğinden seçilmez.") { if case .manual = $0 { true } else { false } }
                    section("Korunuyor", "Bunlara dokunmuyoruz; nedeni kartında yazar.") { if case .blocked = $0 { true } else { false } }
                }
                .padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 130)
            }
        }
    }

    /// Bulgular "silsem olur mu?" sorusunun cevabına göre gruplanır, büyükten küçüğe.
    @ViewBuilder private func section(_ title: String, _ detail: String, where matches: (Verdict) -> Bool) -> some View {
        let items = visible.filter { matches($0.verdict) }
        if !items.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textPrimary).accessibilityAddTraits(.isHeader)
                Text("\(items.count) öğe, \(Format.bytes(items.reduce(0) { $0 + $1.size })). \(detail)")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
            }
            .padding(.top, 8).padding(.leading, 2)
            ForEach(items) { card($0) }
        }
    }

    private var categoryPills: some View {
        FlowLayout(spacing: 8) {
            ForEach(model.grouped, id: \.category) { group in
                let c = group.category
                Button { filter = .category(c) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: c.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
                        Text(c.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(Format.bytes(model.summary(.category(c)).bytes))
                            .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.textSecondary)
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.stroke))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func card(_ f: Finding) -> some View { FindingCard(finding: f) { askAI($0) } }

    // MARK: Mesaj kutusu (yüzen çubuk)

    private var composer: some View {
        let chosen = model.selection(in: scope)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(chosen.count) öğe seçili")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Text(Format.bytes(chosen.bytes))
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if case .files = scope {} else {
                Button("Güvenli olanları seç") { model.selectRecommended(in: scope) }.buttonStyle(SoftButtonStyle())
            }
            Button("Seçimi temizle") { model.clearSelection(in: scope) }
                .buttonStyle(SoftButtonStyle()).disabled(chosen.count == 0)
            Button { confirming = Confirmation(items: model.chosen(in: scope)) } label: { Label("Çöp Kutusu'na taşı", systemImage: "trash.fill") }
                .buttonStyle(PrimaryButtonStyle()).disabled(chosen.count == 0 || !model.canClean)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
    }
}
