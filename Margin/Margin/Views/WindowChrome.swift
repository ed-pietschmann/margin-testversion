import AppKit
import SwiftUI

/// Gives SwiftUI access to the hosting `NSWindow` and applies Margin's borderless chrome:
/// transparent, hidden title bar with the traffic lights floating over the sidebar.
struct WindowAccessor: NSViewRepresentable {
    var onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> AccessorView {
        let view = AccessorView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: AccessorView, context: Context) {}

    final class AccessorView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        private var trafficLights: TrafficLightPositioner?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            WindowAccessor.applyChrome(to: window)
            trafficLights = TrafficLightPositioner(window: window)
            onWindow?(window)
        }
    }

    static func applyChrome(to window: NSWindow) {
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = false
        window.backgroundColor = .windowBackgroundColor
        // Margin has its own tabs; hide the system window tab bar and its menu items.
        window.tabbingMode = .disallowed
    }
}

/// Centers the traffic lights on the top bar's middle line and aligns them with the sidebar
/// content. AppKit lays the title bar out again on resize, full screen, key and title changes
/// and moves the buttons back, so their frames are watched and the position reapplied.
final class TrafficLightPositioner {
    /// Distance from the window's left edge to the close button.
    static let leadingInset: CGFloat = 16
    /// Vertical center, measured from the window's top edge.
    static let centerY: CGFloat = Theme.topBarHeight / 2

    private weak var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var buttonSpacing: CGFloat?
    private var isApplyScheduled = false

    init(window: NSWindow) {
        self.window = window
        let names: [Notification.Name] = [
            NSWindow.didResizeNotification,
            NSWindow.didEndLiveResizeNotification,
            NSWindow.didExitFullScreenNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.apply() }
            }
        }
        // A title change (every page load) relays the title bar without any window notification.
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(type) else { continue }
            button.postsFrameChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: button, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleApply() }
            })
        }
        apply()
        // The title bar finishes its first layout after the window appears.
        DispatchQueue.main.async { [weak self] in self?.apply() }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Coalesces bursts of frame changes into one apply after AppKit's layout pass.
    /// Moving the buttons ourselves posts notifications too; `apply` skips buttons already
    /// in place, so that settles after one extra round.
    private func scheduleApply() {
        guard !isApplyScheduled else { return }
        isApplyScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.isApplyScheduled = false
            self?.apply()
        }
    }

    func apply() {
        guard let window, !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton),
              let titlebarView = close.superview,
              let container = titlebarView.superview else { return }

        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0) }
        if buttonSpacing == nil, buttons.count > 1 {
            buttonSpacing = buttons[1].frame.minX - buttons[0].frame.minX
        }

        // The title bar is shorter than the top bar; grow it so the buttons are not clipped.
        let neededHeight = Self.centerY * 2
        if container.frame.height < neededHeight {
            var frame = container.frame
            frame.size.height = neededHeight
            frame.origin.y = window.frame.height - neededHeight
            container.frame = frame
        }

        let centerInWindow = NSPoint(x: 0, y: window.frame.height - Self.centerY)
        let center = titlebarView.convert(centerInWindow, from: nil)
        for (index, button) in buttons.enumerated() {
            let origin = NSPoint(
                x: Self.leadingInset + CGFloat(index) * (buttonSpacing ?? 20),
                y: center.y - button.frame.height / 2
            )
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }
}

/// Transparent area that moves the window on drag and zooms it on double-click,
/// like a regular title bar.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}
