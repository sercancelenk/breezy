// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CleanerApp",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "CleanerApp", targets: ["CleanerApp"])],
    targets: [
        .target(name: "CleanerCore"),
        .target(name: "DiskScanner", dependencies: ["CleanerCore"]),
        .testTarget(name: "DiskScannerTests", dependencies: ["DiskScanner", "Safety", "TestSupport"]),
        .target(name: "Safety", dependencies: ["CleanerCore"]),
        .testTarget(name: "SafetyTests", dependencies: ["Safety", "TestSupport"]),
        .target(name: "Rules", dependencies: ["CleanerCore", "DiskScanner", "Safety"]),
        .testTarget(name: "RulesTests", dependencies: ["Rules", "DiskScanner", "TestSupport"]),
        .target(name: "Preferences", dependencies: ["CleanerCore"]),
        .testTarget(name: "PreferencesTests", dependencies: ["Preferences", "TestSupport"]),
        .target(name: "DiskMonitor"),
        .testTarget(name: "DiskMonitorTests", dependencies: ["DiskMonitor"]),
        .target(name: "RunningApps"),
        .testTarget(name: "RunningAppsTests", dependencies: ["RunningApps"]),
        .target(name: "AI", dependencies: ["CleanerCore", "Preferences"]),
        .testTarget(name: "AITests", dependencies: ["AI", "Preferences", "TestSupport"]),
        .target(name: "Cleaning", dependencies: ["CleanerCore", "DiskScanner", "Safety"]),
        .testTarget(name: "CleaningTests", dependencies: ["Cleaning", "DiskScanner", "TestSupport"]),
        .target(name: "AppModel", dependencies: ["CleanerCore", "DiskMonitor", "DiskScanner", "Rules", "Safety", "Preferences", "AI", "Cleaning"]),
        .testTarget(name: "AppModelTests", dependencies: ["AppModel", "DiskMonitor", "DiskScanner", "Rules", "TestSupport"]),
        .executableTarget(name: "CleanerApp",
                          dependencies: ["AppModel", "CleanerCore", "AI", "Cleaning", "Preferences", "DiskMonitor", "DiskScanner", "RunningApps"]),
        .testTarget(name: "CleanerAppTests", dependencies: ["CleanerApp", "DiskScanner", "TestSupport"]),
        .target(name: "TestSupport", dependencies: ["AI", "Cleaning"]),
        .testTarget(name: "CleanerCoreTests", dependencies: ["CleanerCore", "TestSupport"]),
    ]
)
