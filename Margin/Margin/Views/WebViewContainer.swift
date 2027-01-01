import SwiftUI
import WebKit

/// Hosts the selected tab's `WKWebView`. Every tab owns its web view; switching tabs swaps
/// the subview instead of recreating anything, so background tabs keep their state.
struct WebViewContainer: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> ContainerView {
        ContainerView()
    }

    func updateNSView(_ nsView: ContainerView, context: Context) {
        nsView.show(webView)
    }

    final class ContainerView: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            // SwiftUI's clipShape does not clip AppKit views; round the corners here so the
            // page matches the card around it.
            wantsLayer = true
            layer?.cornerRadius = Theme.cardRadius
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func show(_ webView: WKWebView) {
            guard webView.superview !== self else { return }
            subviews.forEach { $0.removeFromSuperview() }
            webView.removeFromSuperview()
            webView.frame = bounds
            webView.autoresizingMask = [.width, .height]
            webView.alphaValue = 1
            addSubview(webView)
        }
    }
}
