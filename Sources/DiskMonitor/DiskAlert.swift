import Foundation
import Security
import ServiceManagement
import UserNotifications

/// Eşik aşılınca bir kez uyarır; doluluk belirgin biçimde düşmeden tekrar uyarmaz.
public enum AlertPolicy {
    static let resetMargin = 0.02

    public static func decide(_ usage: DiskUsage, wasWarned: Bool,
                              threshold: Double = DiskMonitor.defaultThreshold) -> (notify: Bool, warned: Bool) {
        if DiskMonitor.shouldWarn(usage, threshold: threshold) { return (!wasWarned, true) }
        return (false, wasWarned && usage.fraction > threshold - resetMargin)
    }
}

/// Günlük kontrol ajanının kaydı uygulamanın imzasına ve yerine bağlıdır; ikisi değişince kayıt "açık" görünse de
/// çalışmayabilir. Bu yüzden kaydı kimin yaptığı saklanır.
public enum AgentRegistration {
    public enum Status: Sendable { case enabled, notRegistered, requiresApproval }
    public enum Action: Equatable, Sendable { case none, register, renew }

    public static func action(status: Status, registeredBy: String?, current: String) -> Action {
        switch status {
        case .requiresApproval: .none          // kullanıcı kapatmış; kararına dokunulmaz
        case .notRegistered: .register
        case .enabled: registeredBy == current ? .none : .renew
        }
    }
}

public enum DiskAlert {
    public static let checkArgument = "--check-disk"
    static let agentPlist = "com.sercancelenk.breezy.diskcheck.plist"
    private static let ownerKey = "diskAgentOwner", warnedKey = "diskAlertWarned"

    /// `swift run` gibi .app dışı çalıştırmalarda UserNotifications/SMAppService çöker.
    static var isBundled: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// Uygulama açılışında: bildirim izni ister, günlük kontrol ajanını kaydeder ya da kaydını yeniler.
    public static func setUp() {
        guard isBundled else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        Task.detached { await registerAgent() }
    }

    private static func registerAgent() async {
        let agent = SMAppService.agent(plistName: agentPlist)
        let status: AgentRegistration.Status = switch agent.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .notRegistered
        }
        let current = signer + "|" + Bundle.main.bundleURL.path
        let action = AgentRegistration.action(status: status, registeredBy: UserDefaults.standard.string(forKey: ownerKey), current: current)
        guard action != .none else { return }
        if action == .renew { try? await agent.unregister() }
        // Başarısızsa sahibi yazılmaz; bir sonraki açılışta yeniden denenir.
        if (try? agent.register()) != nil { UserDefaults.standard.set(current, forKey: ownerKey) }
    }

    /// İmzalayan ekip; ad-hoc imzada ekip yoktur.
    private static var signer: String {
        var code: SecCode?, still: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return "bilinmiyor" }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String ?? "ad-hoc"
    }

    /// LaunchAgent çağrısı: eşik yeni aşıldıysa bildirim gönderir.
    public static func checkAndNotify() async {
        guard isBundled, let usage = try? DiskMonitor.current() else { return }
        let defaults = UserDefaults.standard
        let decision = AlertPolicy.decide(usage, wasWarned: defaults.bool(forKey: warnedKey))
        guard decision.notify else { defaults.set(decision.warned, forKey: warnedKey); return }
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = "Breezy"
        content.body = DiskMonitor.message(for: usage)
        content.sound = .default
        do {
            try await center.add(UNNotificationRequest(identifier: "disk-usage", content: content, trigger: nil))
            defaults.set(true, forKey: warnedKey)
        } catch {}
    }
}
