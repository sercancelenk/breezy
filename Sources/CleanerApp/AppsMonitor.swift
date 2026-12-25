import SwiftUI
import RunningApps

/// Menüdeki uygulama sayısı ile sayfadaki liste aynı kaynaktan gelir.
@MainActor @Observable
final class AppsMonitor {
    private(set) var apps: [RunningApp] = []

    func refresh() { apps = RunningApps.list(limit: .max) }
}
