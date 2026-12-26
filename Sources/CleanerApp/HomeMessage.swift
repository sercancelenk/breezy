import Foundation
import AppModel
import CleanerCore

/// Ana sayfanın iki cümlesi: diskin durumu ve şimdi yapılacak tek şey. Puan ya da korkutma yok; yalnızca ölçülen yazar.
struct HomeMessage: Equatable {
    enum Action: Equatable { case scan, cancel, clean, review, openTrash, history }

    let headline: String
    let detail: String
    var primary: Action?
    var secondary: Action?

    @MainActor init(_ model: ScanViewModel, now: Date = Date()) {
        let full = model.disk.map { "Diskin %\($0.percent) dolu. " } ?? ""
        let all = model.summary(.overview, now: now), safe = model.recommendedFindings
        let safeBytes = safe.reduce(0) { $0 + $1.size }, atLeast = all.isPartial ? "En az " : ""
        let total = "\(atLeast)\(Format.bytes(all.bytes))"

        switch model.phase {
        case .cleaning:
            self.init("Çöp Kutusu'na taşınıyor…", "Her öğe taşınmadan hemen önce bir kez daha denetleniyor.")
            return
        case .scanning:
            let places = FindingCategory.allCases.filter { $0 != .large }
            self.init(full + "Taranıyor: \(places.count) yerden \(places.filter(model.finishedCategories.contains).count) tanesi bitti.",
                      "Tarama hiçbir şeyi silmez ya da değiştirmez.", secondary: .cancel)
            return
        case .done:
            if let r = model.report, !r.trashed.isEmpty {
                self.init("\(r.trashed.count) öğe (\(Format.bytes(r.reclaimedBytes))) Çöp Kutusu'na taşındı.",
                          "Yer, Çöp Kutusu'nu boşaltınca açılır. O zamana kadar geri alabilirsin.", primary: .openTrash, secondary: .history)
                return
            }
        case .idle, .ready: break
        }

        if all.scannedAt == nil {
            self.init(full + "Yeri neyin kapladığını görmek için bir tarama yeter.", Promise.line + " Tarama hiçbir şeyi silmez.", primary: .scan)
        } else if all.isSaved {
            self.init(full + "Son taramada \(total) temizlenebilir görünüyordu.",
                      "\(all.age.map { "Sonuç önceki açılıştan: \($0). " } ?? "")Temizlemek için yeniden tara; her öğe o anki haliyle değerlendirilir.", primary: .scan)
        } else if all.count == 0 {
            self.init(full + (all.isPartial ? "Okuyabildiğimiz yerlerde temizlenecek bir şey yok." : "Temizlenecek bir şey yok."),
                      all.age.map { Format.sentence($0) + ". Şimdi yapman gereken bir şey yok." } ?? "", secondary: .scan)
        } else if safe.isEmpty {
            self.init(full + "\(total) senin kararını bekliyor.", "Güvenli olduğu kesin bir öğe bulamadık; hiçbiri kendiliğinden seçilmez.",
                      primary: .review, secondary: .scan)
        } else {
            let what = "\(safe.count) öğe (\(Format.bytes(safeBytes))) gerekirse kendiliğinden ya da tek komutla geri gelir."
            let isStale = all.state == .stale || all.scannedAt.map { now.timeIntervalSince($0) > MenuSummary.staleAfter } ?? false
            self.init(full + "\(total) temizlenebilir görünüyor.",
                      isStale ? "\(all.age.map { "Bu sonuç eski: \($0). " } ?? "")Önce yeniden taramak iyi olur."
                          : all.isPartial ? what + " Bazı yerler okunamadı; gerçek sayı daha yüksek olabilir." : what,
                      primary: isStale ? .scan : .clean, secondary: isStale ? .clean : nil)
        }
    }

    private init(_ headline: String, _ detail: String, primary: Action? = nil, secondary: Action? = nil) {
        self.headline = headline; self.detail = detail; self.primary = primary; self.secondary = secondary
    }
}
