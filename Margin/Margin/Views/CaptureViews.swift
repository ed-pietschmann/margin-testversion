import SwiftUI

/// Camera menu in the top bar: screenshots and recordings of the page or the window.
struct CaptureMenu: View {
    let state: BrowserState

    /// Page captures need a loaded web page in front, not the start page or the PDF editor.
    private var hasPage: Bool {
        guard let tab = state.selectedTab else { return false }
        return !tab.isBlank && tab.pdfEditor == nil
    }

    var body: some View {
        Menu {
            Section("Bildschirmfoto") {
                Group {
                    Button("Sichtbarer Teil der Seite") { Capture.screenshot(.visiblePage, state: state) }
                    Button("Ganze Seite") { Capture.screenshot(.fullPage, state: state) }
                    Button("Bereich auswählen …") { Capture.screenshot(.area, state: state) }
                }
                .disabled(!hasPage)
                Button("Ganzes Fenster mit Tabs") { Capture.screenshot(.window, state: state) }
            }
            Section("Bildschirmaufnahme") {
                Button("Nur die Seite") { Recorder.shared.record(.page, state: state) }
                    .disabled(!hasPage)
                Button("Bereich auswählen …") { Recorder.shared.record(.area, state: state) }
                Button("Ganzes Fenster mit Tabs") { Recorder.shared.record(.window, state: state) }
            }
            .disabled(!Recorder.isSupported || Recorder.shared.isRecording)
        } label: {
            Image(systemName: "camera.viewfinder").font(.system(size: 14, weight: .medium))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(ChromeButtonStyle())
        .fixedSize()
        .help(String(localized: "Bildschirmfoto oder Aufnahme"))
        .accessibilityLabel(String(localized: "Bildschirmfoto oder Aufnahme"))
    }
}

/// Red dot, running time and stop button while Margin records itself.
struct RecordingIndicator: View {
    private let recorder = Recorder.shared

    var body: some View {
        if let startedAt = recorder.startedAt {
            Button { recorder.stop() } label: {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 8, height: 8)
                    Text(timerInterval: startedAt...Date.distantFuture, countsDown: false)
                        .font(Theme.font(12, weight: .medium))
                        .monospacedDigit()
                    Image(systemName: "stop.fill").font(.system(size: 9))
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(Color.red.opacity(0.14)))
                .foregroundStyle(Color.red)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Aufnahme beenden"))
            .accessibilityLabel(String(localized: "Aufnahme beenden"))
        }
    }
}

/// Dims the window; dragging cuts out the area to capture. Esc cancels.
struct AreaSelectionView: View {
    let purpose: AreaPurpose
    let state: BrowserState

    @State private var start: CGPoint?
    @State private var current: CGPoint?

    private var rect: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(start.x - current.x), height: abs(start.y - current.y))
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                // The dim layer with the selection punched out.
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: proxy.size))
                    if let rect { path.addRect(rect) }
                }
                .fill(Color.black.opacity(0.35), style: FillStyle(eoFill: true))

                if let rect {
                    Rectangle()
                        .strokeBorder(Color.white, lineWidth: 1)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                    Text("\(Int(rect.width)) × \(Int(rect.height))")
                        .font(Theme.font(11, weight: .medium))
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.black.opacity(0.6)))
                        .foregroundStyle(.white)
                        .offset(x: rect.minX, y: max(rect.minY - 24, 4))
                } else {
                    hint
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        start = value.startLocation
                        current = value.location
                    }
                    .onEnded { _ in
                        let selection = rect ?? .zero
                        start = nil
                        current = nil
                        Capture.finishArea(selection, state: state)
                    }
            )
        }
        .onHover { inside in
            if inside { NSCursor.crosshair.push() } else { NSCursor.pop() }
        }
        .onDisappear { NSCursor.arrow.set() }
        .onKeyPress(.escape) {
            state.areaPurpose = nil
            return .handled
        }
        .focusable()
        .focusEffectDisabled()
        .onAppear { NSCursor.crosshair.set() }
    }

    private var hint: some View {
        HStack(spacing: 10) {
            Image(systemName: purpose == .recording ? "record.circle" : "camera.viewfinder")
            Text(purpose == .recording
                 ? "Bereich für die Aufnahme aufziehen"
                 : "Bereich für das Bildschirmfoto aufziehen")
            Button("Abbrechen") { state.areaPurpose = nil }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .font(Theme.font(13, weight: .medium))
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .frame(height: 40)
        .marginFloatingPanel()
    }
}
