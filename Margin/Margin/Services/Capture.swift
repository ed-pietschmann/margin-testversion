import AppKit
import Observation
@preconcurrency import ScreenCaptureKit
import WebKit

/// Screenshots and screen recordings of Margin itself, saved to Downloads.
///
/// The page (visible part, whole length, or a chosen area) is captured by WebKit and needs no
/// permission. The whole window and recordings go through ScreenCaptureKit; macOS asks once
/// for permission to record the screen. Only Margin's own window is ever captured.
enum CaptureKind {
    enum Screenshot { case visiblePage, fullPage, area, window }
    enum Recording { case page, area, window }
}

/// What a drag on the page selects an area for.
enum AreaPurpose: Equatable { case screenshot, recording }

@MainActor
enum Capture {
    // MARK: Screenshots

    static func screenshot(_ kind: CaptureKind.Screenshot, state: BrowserState) {
        guard let tab = state.selectedTab else { return }
        switch kind {
        case .visiblePage:
            tab.webView.takeSnapshot(with: nil) { image, _ in
                save(image, state: state)
            }
        case .fullPage:
            Task { await screenshotFullPage(tab.webView, state: state) }
        case .area:
            state.areaPurpose = .screenshot
        case .window:
            Task { await screenshotWindow(state: state) }
        }
    }

    /// Finishes an area selection. `rect` is in window coordinates, origin top left.
    static func finishArea(_ rect: CGRect, state: BrowserState) {
        let purpose = state.areaPurpose
        state.areaPurpose = nil
        guard rect.width > 8, rect.height > 8 else { return }
        switch purpose {
        case .screenshot:
            guard let webView = state.selectedTab?.webView,
                  let pageRect = webViewRect(of: webView) else { return }
            let local = rect.intersection(pageRect).offsetBy(dx: -pageRect.minX, dy: -pageRect.minY)
            guard !local.isEmpty else { return }
            let configuration = WKSnapshotConfiguration()
            configuration.rect = local
            webView.takeSnapshot(with: configuration) { image, _ in save(image, state: state) }
        case .recording:
            Task { await Recorder.shared.start(rect: rect, state: state) }
        case nil:
            break
        }
    }

    /// Asks macOS once; until the user allows it, explains where to switch it on.
    static func hasScreenCaptureAccess(state: BrowserState) -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        CGRequestScreenCaptureAccess()
        showPermissionHint(state: state)
        return false
    }

    private static func screenshotWindow(state: BrowserState) async {
        guard let window = state.window, hasScreenCaptureAccess(state: state) else { return }
        do {
            let filter = try await windowFilter(for: window)
            let configuration = SCStreamConfiguration()
            let scale = window.backingScaleFactor
            configuration.width = Int(window.frame.width * scale)
            configuration.height = Int(window.frame.height * scale)
            configuration.showsCursor = false
            configuration.ignoreShadowsSingleWindow = true
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            save(NSImage(cgImage: image, size: window.frame.size), state: state)
        } catch {
            showPermissionHint(state: state)
        }
    }

    // MARK: Helpers

    /// The web view's frame in window coordinates with the origin at the top left.
    static func webViewRect(of webView: WKWebView) -> CGRect? {
        guard let window = webView.window, let content = window.contentView else { return nil }
        let inWindow = webView.convert(webView.bounds, to: nil)
        return CGRect(x: inWindow.minX, y: content.bounds.height - inWindow.maxY,
                      width: inWindow.width, height: inWindow.height)
    }

    static func windowFilter(for window: NSWindow) async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let scWindow = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
            throw CocoaError(.fileReadUnknown)
        }
        return SCContentFilter(desktopIndependentWindow: scWindow)
    }

    static func showPermissionHint(state: BrowserState) {
        state.showNotice(.init(
            text: String(localized: "Erlaube „Bildschirmaufnahme“ für Margin, dann neu starten."),
            settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"),
            isError: true
        ))
    }

    static func fileURL(prefix: String, ext: String) -> URL? {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "yyyy-MM-dd 'um' HH.mm.ss"
        return PDFEditor.uniqueURL(in: downloads, name: "\(prefix) \(formatter.string(from: .now))", ext: ext)
    }

    private static func save(_ image: NSImage?, state: BrowserState) {
        guard let image, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
              let url = fileURL(prefix: "Margin Bildschirmfoto", ext: "png"),
              (try? png.write(to: url)) != nil else {
            state.showNotice(.init(text: String(localized: "Bildschirmfoto fehlgeschlagen."), isError: true))
            return
        }
        state.showNotice(.init(text: String(localized: "Bildschirmfoto gesichert"), fileURL: url, isImage: true))
    }

    /// WebKit only paints what is near the viewport, so the page is scrolled through screen by
    /// screen and the pieces are stitched together. Fixed and sticky bars show up only once.
    /// At most 16 000 points tall; the reader's scroll position is restored afterwards.
    private static func screenshotFullPage(_ webView: WKWebView, state: BrowserState) async {
        let measure = "[window.scrollY, window.innerHeight, Math.max(document.documentElement.scrollHeight, document.body ? document.body.scrollHeight : 0)]"
        guard let metrics = (try? await webView.evaluateJavaScript(measure)) as? [Double], metrics.count == 3,
              metrics[1] > 0 else {
            save(nil as NSImage?, state: state)
            return
        }
        let originalY = metrics[0], viewport = metrics[1]
        let total = min(metrics[2], 16_000)
        let scale = webView.window?.backingScaleFactor ?? 2
        let width = webView.bounds.width
        let pixelWidth = Int(width * scale), pixelHeight = Int(total * scale)
        guard let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            save(nil as NSImage?, state: state)
            return
        }

        var offset = 0.0
        var isFirst = true
        var pieces = 0
        while offset < total, pieces < 40 {
            pieces += 1
            let actual = (try? await webView.evaluateJavaScript("window.scrollTo(0, \(offset)); window.scrollY")) as? Double ?? offset
            if !isFirst {
                _ = try? await webView.evaluateJavaScript(hideFixedScript, in: nil, contentWorld: .defaultClient)
            }
            try? await Task.sleep(for: .milliseconds(180))
            let configuration = WKSnapshotConfiguration()
            configuration.afterScreenUpdates = false
            guard let piece = try? await webView.takeSnapshot(configuration: configuration),
                  let cgPiece = piece.cgImage(forProposedRect: nil, context: nil, hints: nil) else { break }
            // CGContext's origin is bottom left; the piece belongs at `actual` from the top.
            let pieceHeight = min(viewport, total - actual)
            let drawRect = CGRect(x: 0, y: (total - actual - viewport) * scale,
                                  width: width * scale, height: viewport * scale)
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: (total - actual - pieceHeight) * scale,
                                    width: width * scale, height: pieceHeight * scale))
            context.draw(cgPiece, in: drawRect)
            context.restoreGState()
            isFirst = false
            // Stop at the end, or when the page would not scroll any further.
            if actual + viewport >= total - 1 || actual < offset - 1 { break }
            offset = actual + viewport
        }

        _ = try? await webView.evaluateJavaScript(showFixedScript, in: nil, contentWorld: .defaultClient)
        _ = try? await webView.evaluateJavaScript("window.scrollTo(0, \(originalY)); true")
        guard let image = context.makeImage() else {
            save(nil as NSImage?, state: state)
            return
        }
        save(NSImage(cgImage: image, size: CGSize(width: width, height: total)), state: state)
    }

    private static let hideFixedScript = """
    for (const el of document.querySelectorAll("body *")) {
      const p = getComputedStyle(el).position;
      if ((p === "fixed" || p === "sticky") && !el.hasAttribute("data-margin-hidden")) {
        el.setAttribute("data-margin-hidden", el.style.visibility || "");
        el.style.visibility = "hidden";
      }
    }
    true;
    """

    private static let showFixedScript = """
    for (const el of document.querySelectorAll("[data-margin-hidden]")) {
      el.style.visibility = el.getAttribute("data-margin-hidden");
      el.removeAttribute("data-margin-hidden");
    }
    true;
    """
}

/// Records Margin's window, the page in front, or an area of it, as a movie in Downloads.
@MainActor
@Observable
final class Recorder: NSObject {
    static let shared = Recorder()

    private(set) var startedAt: Date?
    var isRecording: Bool { startedAt != nil }

    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var output: AnyObject?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private weak var state: BrowserState?

    static var isSupported: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }

    func record(_ kind: CaptureKind.Recording, state: BrowserState) {
        switch kind {
        case .area:
            state.areaPurpose = .recording
        case .page:
            guard let webView = state.selectedTab?.webView, let rect = Capture.webViewRect(of: webView) else { return }
            Task { await start(rect: rect, state: state) }
        case .window:
            Task { await start(rect: nil, state: state) }
        }
    }

    /// `rect`: the part of the window to record, in window coordinates; `nil` for all of it.
    func start(rect: CGRect?, state: BrowserState) async {
        guard #available(macOS 15, *), !isRecording, let window = state.window,
              Capture.hasScreenCaptureAccess(state: state) else { return }
        do {
            let filter = try await Capture.windowFilter(for: window)
            let area = rect ?? CGRect(origin: .zero, size: window.frame.size)
            let scale = window.backingScaleFactor
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = area
            // Even pixel sizes keep the video encoder happy.
            configuration.width = Int(area.width * scale) / 2 * 2
            configuration.height = Int(area.height * scale) / 2 * 2
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            configuration.showsCursor = true
            configuration.capturesAudio = true
            configuration.ignoreShadowsSingleWindow = true

            guard let url = Capture.fileURL(prefix: "Margin Aufnahme", ext: "mov") else { return }
            let outputConfiguration = SCRecordingOutputConfiguration()
            outputConfiguration.outputURL = url
            outputConfiguration.outputFileType = .mov
            let recording = SCRecordingOutput(configuration: outputConfiguration, delegate: self)

            let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
            try stream.addRecordingOutput(recording)
            try await stream.startCapture()
            self.stream = stream
            self.output = recording
            self.fileURL = url
            self.state = state
            startedAt = .now
        } catch {
            Capture.showPermissionHint(state: state)
        }
    }

    func stop() {
        guard let stream else { return }
        Task {
            try? await stream.stopCapture()
            finish()
        }
    }

    private func finish() {
        let url = fileURL
        stream = nil
        output = nil
        fileURL = nil
        startedAt = nil
        if let url, FileManager.default.fileExists(atPath: url.path) {
            state?.showNotice(.init(text: String(localized: "Aufnahme gesichert"), fileURL: url))
        }
    }
}

@available(macOS 15, *)
extension Recorder: SCRecordingOutputDelegate {
    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in
            self.state?.showNotice(.init(text: String(localized: "Aufnahme fehlgeschlagen: \(error.localizedDescription)"), isError: true))
            self.stream = nil
            self.output = nil
            self.startedAt = nil
        }
    }
}

