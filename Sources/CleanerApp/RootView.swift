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
    @State var filter: SidebarFilter = .all
    @State private var confirming: Confirmation?
    @State private var aiPrompt: AIPrompt?
    @State private var aiNotice: String?
    @State private var hasFDA = true
    @State private var showFailures = false

    private var scope: ScanViewModel.Scope { filter.scope ?? .smart }
    private var visible: [Finding] { model.findings(in: scope) }

    private var showComposer: Bool {
        (model.phase == .ready || model.phase == .done) && !visible.isEmpty
    }

    private var busy: Bool {
        model.phase == .scanning || model.phase == .cleaning || model.categoryScanning != nil
    }

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(filter: $filter, hasFDA: hasFDA)
            ZStack(alignment: .bottom) {
                Theme.canvas.ignoresSafeArea()
                if filter == .apps {
                    RunningAppsView()
                } else if filter == .history {
                    HistoryPage()
                } else if case .files(let folder) = scope {
                    FilesPage(folder: folder, hasFDA: hasFDA, askAI: askAI) { banners.padding(.horizontal, 24) }
                        .id(folder)
                    composer.padding(.horizontal, 24).padding(.bottom, 18)
                } else {
                    VStack(spacing: 0) {
                        hero.padding(.horizontal, 24).padding(.top, 30)
                        banners.padding(.horizontal, 24)
                        content
                    }
                    if showComposer { composer.padding(.horizontal, 24).padding(.bottom, 18) }
                }
            }
        }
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

    // MARK: Hero

    @ViewBuilder private var hero: some View {
        if case .category(let c) = filter {
            PageHero(title: c.title, scope: scope, summary: model.summary(.category(c)), hasFDA: hasFDA) {
                Button { model.startCategoryScan(c) } label: {
                    Label("Bu kategoriyi tara", systemImage: "magnifyingglass").lineLimit(1).fixedSize()
                }
                .buttonStyle(GlassButtonStyle()).disabled(busy)
                .help("Yalnızca “\(c.title)” kategorisini tarar; diğer sonuçlar korunur")
                AIButton(scope: scope) { askAI(nil) }
            }
        } else {
            DiskHero {
                VStack(alignment: .trailing, spacing: 8) {
                    Button { model.startScan() } label: {
                        Label(model.phase == .idle ? "Taramayı başlat" : "Yeniden tara",
                              systemImage: "arrow.clockwise").lineLimit(1).fixedSize()
                    }
                    .buttonStyle(GlassButtonStyle()).disabled(busy)
                    AIButton(scope: scope) { askAI(nil) }
                }
            }
        }
    }

    // MARK: Bantlar

    @ViewBuilder private var banners: some View {
        VStack(spacing: 6) {
            if let notice = model.settingsNotice {
                banner(icon: "gearshape.fill", tint: Theme.amber, text: notice) {
                    Button("Tamam") { model.acknowledgeSettingsNotice() }.buttonStyle(SoftButtonStyle())
                }
            }
            if !hasFDA {
                banner(icon: "lock.shield.fill", tint: Theme.amber,
                       text: "Tam Disk Erişimi verilmedi; bazı klasörler taranamayabilir. " + Promise.line) {
                    Button("Ayarları aç") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }.buttonStyle(SoftButtonStyle())
                }
            }
            if let c = model.categoryScanning {
                banner(icon: "magnifyingglass", tint: Theme.blue, text: "“\(c.title)” taranıyor…") {
                    ProgressView().controlSize(.small)
                    Button("İptal") { model.cancelCategoryScan() }.buttonStyle(SoftButtonStyle())
                }
            }
            if filter == .all, model.phase == .ready, model.recommendedBytes > 0 {
                banner(icon: "checkmark.seal.fill", tint: Theme.mint,
                       text: "\(Format.bytes(model.recommendedBytes)) güvenle temizlenebilir. Gerisine sen karar ver.") {
                    Button("Önerilenleri seç") { model.selectRecommended() }.buttonStyle(SoftButtonStyle())
                }
            }
            if !model.settings.aiEnabled, model.settings.activeProfile != nil {
                banner(icon: "sparkles", tint: Theme.blue, text: "AI profilin hazır ama AI desteği kapalı.") {
                    Button("AI'yı aç") { model.settings.aiEnabled = true; model.saveSettings() }
                        .buttonStyle(SoftButtonStyle())
                }
            }
            if let status = model.aiStatus {
                banner(icon: "sparkles", tint: Theme.blue, text: status) { EmptyView() }
            }
            if model.phase == .done, let r = model.report {
                banner(icon: r.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                       tint: r.failures.isEmpty ? Theme.mint : Theme.amber, text: Self.outcome(r)) {
                    if !r.failures.isEmpty {
                        Button("Nedenleri gör") { showFailures = true }.buttonStyle(SoftButtonStyle())
                            .popover(isPresented: $showFailures) { FailureList(failures: r.failures) }
                    }
                    if !r.trashed.isEmpty {
                        Button("Geri al") { filter = .history }.buttonStyle(SoftButtonStyle())
                        Button("Çöp Kutusu'nu aç") {
                            NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
                        }.buttonStyle(SoftButtonStyle())
                    }
                }
            }
            if let gain = model.gain {
                banner(icon: "sparkles", tint: Theme.mint, text: Self.text(gain)) {
                    Button("Tamam") { model.dismissGain() }.buttonStyle(SoftButtonStyle())
                }
            }
        }
        .padding(.top, 12)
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

    private var notScanned: Bool {
        if case .category(let c) = filter { return model.summary(.category(c)).state == .notScanned }
        return model.summary(.overview).state == .notScanned && model.findings.isEmpty
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case _ where model.phase != .scanning && model.phase != .cleaning && notScanned:
            EmptyState(symbol: "externaldrive.badge.checkmark", title: "Henüz taranmadı",
                       message: "Gereksiz dosyaları bulmak için taramayı başlat.\n" + Promise.line) {
                if case .category(let c) = filter {
                    Button("“\(c.title)” kategorisini tara") { model.startCategoryScan(c) }.buttonStyle(AuroraButtonStyle())
                } else {
                    Button("Taramayı başlat") { model.startScan() }.buttonStyle(AuroraButtonStyle())
                }
            }
        case .scanning, .cleaning:
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text(model.phase == .scanning ? "Taranıyor…" : "Çöp Kutusu'na taşınıyor…")
                    .font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                if model.phase == .scanning {
                    Button("İptal") { model.cancelScan() }.buttonStyle(SoftButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            if visible.isEmpty {
                EmptyState(symbol: "checkmark.circle.fill", title: "Temiz",
                           message: "Burada önerilecek bir şey bulunamadı.") {
                    if case .category(let c) = filter {
                        Button("Sadece “\(c.title)” kategorisini tara") { model.startCategoryScan(c) }
                            .buttonStyle(SoftButtonStyle()).disabled(busy)
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if case .all = filter {
                            categoryPills
                            ForEach(model.grouped, id: \.category) { group in
                                sectionHeader(group.category.title)
                                ForEach(group.items) { card($0) }
                            }
                        } else {
                            ForEach(visible) { card($0) }
                        }
                    }
                    .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 130)
                }
            }
        }
    }

    private var categoryPills: some View {
        FlowLayout(spacing: 8) {
                ForEach(model.grouped, id: \.category) { group in
                    let c = group.category
                    Button { filter = .category(c) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: c.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(c.tint)
                            Text(c.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            Text(Format.bytes(model.summary(.category(c)).bytes))
                                .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.textSecondary)
                        }
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(Theme.stroke))
                    }
                    .buttonStyle(.plain)
                }
        }
    }

    private func card(_ f: Finding) -> some View { FindingCard(finding: f) { askAI($0) } }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Theme.textSecondary)
            .padding(.top, 10).padding(.leading, 4)
    }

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
                .buttonStyle(AuroraButtonStyle()).disabled(chosen.count == 0 || !model.canClean)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        .shadow(color: Theme.aubergine.opacity(0.18), radius: 18, y: 8)
    }
}
