import SwiftUI
import AppModel
import AI
import CleanerCore

struct ConfirmSheet: View {
    @Environment(ScanViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Ekran açılırkenki seçim; sonradan biten tarama bu listeyi değiştirmez.
    let items: [Finding]
    @State private var acceptsSync = false
    @State private var estimate: ReclaimEstimate?
    /// Bir uygulama açılıp kapanınca uyarılar ve taşınacaklar yeniden hesaplanır.
    @State private var appChanges = 0

    var body: some View {
        let _ = appChanges
        let run = model.dryRun(items), moving = run.movable(includingSynced: acceptsSync)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "trash.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 42, height: 42).background(Theme.accent, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Çöp Kutusu'na taşı").font(.system(size: 20, weight: .bold))
                    Text("\(moving.count) öğe • \(Format.bytes(moving.reduce(0) { $0 + $1.size }))")
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                }
            }
            Text("Öğeler silinmez, Çöp Kutusu'na taşınır ve oradan geri alınabilir. " + space(moving))
                .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
            let risky = moving.filter(Self.isRisky)
            if !risky.isEmpty {
                Label("\(risky.count) öğe geri gelmeyebilir veya bir uygulamayı etkileyebilir.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(run.allowed) { row($0) }
                    if !run.rejected.isEmpty {
                        Text("Bunlar taşınmayacak").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                        ForEach(run.rejected) { row($0) }
                    }
                }
                .padding(2)
            }
            .frame(height: 250)
            if run.needsSyncConsent {
                Toggle(isOn: $acceptsSync) {
                    Text("iCloud ile eşitlenen öğeler diğer aygıtlarımdan da silinsin. Kapalıysa bu öğeler yerinde kalır.")
                        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button("İptal") { dismiss() }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Çöp Kutusu'na taşı") {
                    dismiss()
                    Task { await model.clean(items, includingSynced: acceptsSync) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(moving.isEmpty || !model.canClean)
            }
        }
        .padding(24)
        .frame(width: 620)
        .background(Theme.canvas)
        // Yalnızca gerçekten taşınacaklar ölçülür; liste değişince eski ölçüm iptal olur.
        .task(id: moving.map(\.id)) {
            if let new = await ScanViewModel.reclaimable(moving) { estimate = new }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            appChanges += 1
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            appChanges += 1
        }
    }

    private func space(_ moving: [Finding]) -> String {
        if moving.isEmpty { return "Şu an taşınacak öğe yok." }
        guard let bytes = estimate?.bytes(for: moving) else { return "Çöp Kutusu'nu boşaltınca açılacak alan ölçülüyor…" }
        return "Çöp Kutusu'nu boşaltınca en az \(Format.bytes(bytes)) hemen açılır."
    }
}

private extension ConfirmSheet {
    static func isRisky(_ f: Finding) -> Bool { f.impact.regeneration == .never || f.impact.risk >= .medium }

    /// Tam yol yazılır: aynı adlı iki klasör karışmasın.
    func row(_ f: Finding) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: f.isBlocked ? "lock.fill" : Self.isRisky(f) ? "exclamationmark.triangle.fill" : f.category.symbol)
                .foregroundStyle(f.isBlocked ? Theme.textSecondary : Self.isRisky(f) ? f.impact.tint : Theme.accent).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text((f.url.path as NSString).abbreviatingWithTildeInPath).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                let notes = (f.blockReason.map { [$0] } ?? []) + f.warnings
                ForEach(notes, id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(Theme.textSecondary) }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.bytes(f.size)).monospacedDigit()
                if let n = f.fileCount, n > 1 {
                    Text("\(n.formatted(.number.locale(Format.locale))) dosya").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .font(.system(size: 13))
        .opacity(f.isBlocked ? 0.6 : 1)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .card()
    }
}

struct AIPreviewSheet: View {
    @Environment(ScanViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let prompt: AIPrompt
    @State private var stage = Stage.preview

    private enum Stage { case preview, running, answered }

    private var answered: [Finding] { model.findings(for: prompt) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 42, height: 42).background(Theme.accent, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(stage == .answered ? "AI görüşü" : "AI'a gönderilecek veri")
                        .font(.system(size: 20, weight: .bold))
                    Text(stage == .answered ? "Yalnızca yol ve boyuta göre yorum; dosya içeriği görülmedi."
                                            : "Yalnızca metadata gider; dosya içeriği gönderilmez.")
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                }
            }
            switch stage {
            case .preview:
                ScrollView {
                    Text(prompt.preview)
                        .font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
                .frame(height: 280)
                .card()
            case .running:
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("AI düşünüyor…").font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            case .answered:
                if let err = model.aiError {
                    Label("AI kullanılamadı: \(err)", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13)).foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14).card()
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(answered) { answerRow($0) }
                        }
                        .padding(2)
                    }
                    .frame(height: 280)
                }
            }
            HStack {
                Spacer()
                if stage == .answered {
                    Button("Kapat") { dismiss() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                } else {
                    Button("Vazgeç") { dismiss() }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.cancelAction)
                    Button("Gönder") {
                        stage = .running
                        Task { await model.runAI(prompt); stage = .answered }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(stage == .running)
                }
            }
        }
        .padding(24)
        .frame(width: 640)
        .background(Theme.canvas)
    }

    private func answerRow(_ f: Finding) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: f.category.symbol).foregroundStyle(Theme.accent)
                Text(f.url.lastPathComponent).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer()
                Text(Format.bytes(f.size)).monospacedDigit().foregroundStyle(Theme.textSecondary)
            }
            Text(f.reason).font(.system(size: 13))
            if !f.impact.note.isEmpty {
                Text("Silersen: \(f.impact.note)").font(.system(size: 13)).foregroundStyle(f.impact.tint)
            }
            HStack(spacing: 8) {
                Text("Güven: \(f.confidence.title)").font(.system(size: 11, weight: .semibold))
                ImpactPill(impact: f.impact)
                Text(f.impact.risk.title).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// Gizlilik ve güvenlik taahhütleri; her madde kodda doğrulanabilir (README "Gizlilik ve güvenlik" bölümü).
struct PrivacySheet: View {
    @Environment(\.dismiss) private var dismiss

    private let points: [(icon: String, title: String, text: String)] = [
        ("lock.shield.fill", "Verilerin bu Mac'ten çıkmaz",
         "Varsayılan olarak uygulama ağa hiç bağlanmaz. Tarama, analiz ve temizlik tamamen yerelde yapılır. Hesap, telemetri ya da analitik yoktur."),
        ("eye.slash.fill", "Dosya içeriği asla okunmaz",
         "Uygulama yalnızca ad, yer, boyut ve tarih gibi bilgilere bakar; dosyalarının içi açılmaz. Okuduğu tek dosyalar kendi ayarları, temizlik geçmişi ve son taramasının özetidir (yol, boyut, tarih ve kategori). Bunu her değişiklikte çalışan bir test korur."),
        ("sparkles", "AI isteğe bağlı ve senin onayınla",
         "AI kapalıyken hiçbir şey gönderilmez. Açık olsa bile yalnızca gizlenmiş yol (~/…), boyut ve yaş gider; gönderilecek metin her seferinde önce gösterilir ve sen onaylamadan gitmez. Yerel bir model (örn. Ollama) kullanırsan hiçbir şey Mac'inden çıkmaz."),
        ("key.fill", "API key yalnızca Keychain'de",
         "Anahtarın macOS Keychain'de saklanır; ayar dosyasına, loga ya da başka bir yere yazılmaz."),
        ("trash.fill", "Kalıcı silme yok",
         "Seçtiklerin Çöp Kutusu'na taşınır ve oradan geri alınabilir. Her silmeden önce ne olacağı gösterilir."),
        ("checkmark.shield.fill", "Korunan alanlar",
         "Ev dizini, Belgeler/Masaüstü/İndirilenler gibi kök klasörler, .ssh, .gnupg, Keychain, iCloud Drive ve Mesajlar hiçbir koşulda silinemez. Büyük dosyalar ve geri gelmeyenler asla otomatik seçilmez."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "lock.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 42, height: 42).background(Theme.accent, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Gizlilik ve güvenlik").font(.system(size: 20, weight: .bold))
                    Text("Verilerin senin; bu uygulama onları görmek zorunda değil.")
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(points, id: \.title) { p in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: p.icon).foregroundStyle(Theme.accent).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.title).font(.system(size: 14, weight: .bold))
                                Text(p.text).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(2)
            }
            .frame(height: 340)
            HStack {
                Spacer()
                Button("Tamam") { dismiss() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(Theme.canvas)
    }
}
