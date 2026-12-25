import Foundation

/// "Bunu silsem olur mu?" sorusunun tek cevabı. Tarama, kategori taraması ve toplu seçim aynı kararı kullanır.
public enum Verdict: Sendable, Equatable {
    case recommended
    case manual(String)
    case blocked(String)

    public var title: String {
        switch self {
        case .recommended: "Önerilir"
        case .manual: "Sen karar ver"
        case .blocked: "Korunuyor"
        }
    }

    public var reason: String? {
        switch self {
        case .recommended: nil
        case .manual(let r), .blocked(let r): r
        }
    }
}

public extension Finding {
    /// Güvenli olduğu kanıtlanmayan hiçbir öğe önerilmez. AI bu kararı yalnızca sıkılaştırabilir.
    var verdict: Verdict {
        if let blockReason { return .blocked(blockReason) }
        if impact.userData { return .manual("Kendi dosyan olabilir.") }
        if impact.regeneration == .never { return .manual("Silinirse geri gelmez.") }
        if let caution { return .manual(caution) }
        if impact.isGeneric { return .manual("Bu uygulamayı tanımıyoruz.") }
        if impact.risk >= .medium { return .manual("Uygulamayı ya da çevrimdışı içeriği etkileyebilir.") }
        if min(confidence, ruleConfidence) < .high { return .manual("Emin değiliz; önce bir göz at.") }
        return .recommended
    }

    var isBlocked: Bool { blockReason != nil }
}
