import Foundation

/// Ekranda yazan gün sayıları.
enum Age {
    /// Gelecekteki tarih "bugün" sayılır; saat hatası eskilik kanıtı olmaz.
    static func days(from date: Date, to now: Date) -> Int { max(0, Int(now.timeIntervalSince(date) / 86_400)) }

    static func ago(_ days: Int) -> String { days == 0 ? "bugün" : days == 1 ? "dün" : "\(days) gün önce" }
}
