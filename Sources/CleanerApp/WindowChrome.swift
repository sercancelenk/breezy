import AppKit
import SwiftUI

extension EnvironmentValues {
    /// Tam ekranda pencerenin üç düğmesi yoktur; kenar çubuğu onlara yer ayırmaz.
    @Entry var isFullScreen = false
}

/// Ana pencerenin içeriği ve üç düğmesinin yeri.
struct MainWindow: View {
    @State private var isFullScreen = false

    var body: some View {
        RootView()
            .environment(\.isFullScreen, isFullScreen)
            .background(WindowChrome(isFullScreen: $isFullScreen))
            // Sistem başlık alanının yüksekliğini (66) buna ekler: en küçük pencere 1040 × 772 kalır. İçerik o alanı da kullanır.
            .frame(minWidth: 1040, maxWidth: .infinity, minHeight: 706, maxHeight: .infinity)
    }
}

/// Boş bir araç çubuğu: macOS bununla kapat, küçült ve büyüt düğmelerini içeri alır, onlar da yüzen kenar çubuğunun köşesine oturur.
/// Düğmeler elle taşınmaz; taşınsaydı her boyutlandırmada eski yerlerine dönerlerdi.
struct WindowChrome: NSViewRepresentable {
    @Binding var isFullScreen: Bool

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.onFullScreen = { isFullScreen = $0 }
        return view
    }

    func updateNSView(_ view: Anchor, context: Context) {}

    final class Anchor: NSView {
        var onFullScreen: (Bool) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let window else { return }
            center.addObserver(self, selector: #selector(willEnter), name: NSWindow.willEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(didExit), name: NSWindow.didExitFullScreenNotification, object: window)
            window.styleMask.contains(.fullScreen) ? willEnter() : didExit()
        }

        /// Tam ekranda araç çubuğu ayrı bir şerit olarak içeriğin üstüne binerdi.
        @objc private func willEnter() {
            window?.toolbar = nil
            onFullScreen(true)
        }

        /// Çubuk, tam ekrandan çıkış bitmeden takılırsa düğmeler dar yerlerinde kalır.
        @objc private func didExit() {
            let bar = NSToolbar(identifier: "pencere")
            bar.allowsDisplayModeCustomization = false
            window?.toolbar = bar
            window?.toolbarStyle = .unified
            onFullScreen(false)
        }
    }
}
