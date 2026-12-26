import AppKit
import SwiftUI
import Testing
@testable import CleanerApp

/// Kapat, küçült ve büyüt düğmeleri yüzen kenar çubuğunun içinde, köşesine değmeden durur; boyut değişince de.
@MainActor @Test func windowButtonsSitInsideTheFloatingSidebar() throws {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 772),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.contentView = NSHostingView(rootView: Color.clear.background(WindowChrome(isFullScreen: .constant(false))))
    for size in [CGSize(width: 1040, height: 772), CGSize(width: 1400, height: 900)] {
        window.setFrame(CGRect(origin: .zero, size: size), display: true)
        window.layoutIfNeeded()
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            let button = try #require(window.standardWindowButton(kind)), frame = button.convert(button.bounds, to: nil)
            let top = window.frame.height - frame.maxY, bottom = window.frame.height - frame.minY
            // Panel kenardan 10 içeride; düğmelerle arasında en az 8 kalır, altta marka 52'de başlar.
            #expect(frame.minX >= 18 && top >= 18 && bottom <= 44 && frame.maxX < Metrics.sidebar, "\(kind) \(size)")
        }
    }
    NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
    #expect(window.toolbar == nil)
    NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
    #expect(window.toolbar != nil && window.toolbarStyle == .unified)
}
