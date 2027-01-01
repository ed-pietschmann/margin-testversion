import SwiftUI

// MARK: - Zoom

/// − 100 % + for the current site, with a reset. Lives in the site popover and opens from
/// the zoom badge in the address field.
struct ZoomControl: View {
    let tab: BrowserTab

    var body: some View {
        HStack(spacing: 6) {
            Text("Zoom")
                .font(Theme.font(13))
                .foregroundStyle(Theme.label)
            Spacer(minLength: 8)
            step("minus", String(localized: "Verkleinern (⌘−)")) { tab.zoom(by: -1) }
                .disabled(tab.zoom <= SiteZoom.steps.first! + 0.001)
            Button { tab.resetZoom() } label: {
                Text(tab.zoom.formatted(.percent.precision(.fractionLength(0))))
                    .font(Theme.font(12, weight: .medium))
                    .monospacedDigit()
                    .frame(minWidth: 44)
            }
            .buttonStyle(ChromeButtonStyle())
            .help(String(localized: "Auf 100 % zurücksetzen (⌘0)"))
            step("plus", String(localized: "Vergrößern (⌘+)")) { tab.zoom(by: 1) }
                .disabled(tab.zoom >= SiteZoom.steps.last! - 0.001)
        }
        .disabled(!tab.canZoom)
    }

    private func step(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
        }
        .buttonStyle(ChromeButtonStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Shown in the address field while a site is not at 100 %, so a remembered zoom never
/// surprises. Click for the controls.
struct ZoomBadge: View {
    let tab: BrowserTab
    @State private var isShowing = false

    var body: some View {
        Button { isShowing.toggle() } label: {
            Text(tab.zoom.formatted(.percent.precision(.fractionLength(0))))
                .font(Theme.font(11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.secondaryLabel)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(Capsule().fill(Theme.raisedFill))
        }
        .buttonStyle(.plain)
        .help(String(localized: "Zoom für diese Seite"))
        .popover(isPresented: $isShowing, arrowEdge: .bottom) {
            ZoomControl(tab: tab)
                .padding(12)
                .frame(width: 250)
        }
    }
}

// MARK: - Hide elements

/// Floating bar while "Element ausblenden" is on.
struct PickerBar: View {
    let tab: BrowserTab

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "cursorarrow.click.2")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Klicke auf alles, was verschwinden soll")
                    .font(Theme.font(13, weight: .medium))
                    .foregroundStyle(Theme.label)
                Text(tab.kind.allowsPersistence
                     ? "Bleibt auf dieser Seite auch beim nächsten Besuch weg."
                     : "Gilt nur, solange dieser Tab offen ist.")
                    .font(Theme.font(11))
                    .foregroundStyle(Theme.secondaryLabel)
            }
            Spacer(minLength: 8)
            if tab.userHiddenCount > 0 {
                Text("\(tab.userHiddenCount) ausgeblendet")
                    .font(Theme.font(12))
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondaryLabel)
            }
            Button("Fertig") { tab.stopPickingElement() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: 520)
        .marginFloatingPanel()
    }
}

/// Blocker popover section: start the picker, or bring hidden elements back.
struct HideElementsSection: View {
    let tab: BrowserTab
    var onStart: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(String(localized: "Elemente ausblenden"))
            HStack(spacing: 8) {
                Button {
                    onStart()
                    tab.startPickingElement()
                } label: {
                    Label("Element ausblenden …", systemImage: "cursorarrow.click.2")
                }
                .controlSize(.small)
                .disabled(tab.url == nil)
                if tab.userHiddenCount > 0 {
                    Button("Alle wieder zeigen") { tab.showHiddenElements() }
                        .controlSize(.small)
                }
            }
            Text(tab.userHiddenCount > 0
                 ? "Auf dieser Seite hast du \(tab.userHiddenCount) Elemente ausgeblendet."
                 : "Banner, Shorts, Hinweise: anklicken, und sie bleiben auf dieser Seite weg.")
                .font(Theme.font(11))
                .foregroundStyle(Theme.tertiaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Now playing

/// Media of another tab, at the bottom of the sidebar: pause or resume it and lift the video
/// into a floating window without going to its tab.
struct NowPlayingBar: View {
    let tab: BrowserTab
    let state: BrowserState
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Button { state.select(tab) } label: {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Theme.raisedFill)
                        if let favicon = tab.favicon {
                            Image(nsImage: favicon).resizable().interpolation(.high)
                                .frame(width: 14, height: 14)
                        } else {
                            Image(systemName: "music.note").font(.system(size: 11))
                                .foregroundStyle(Theme.secondaryLabel)
                        }
                    }
                    .frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tab.displayTitle)
                            .font(Theme.font(12, weight: .medium))
                            .foregroundStyle(Theme.label)
                            .lineLimit(1)
                        Text(tab.isInPictureInPicture
                             ? String(localized: "Schwebt")
                             : tab.isPlayingMedia ? String(localized: "Läuft") : String(localized: "Pausiert"))
                            .font(Theme.font(11))
                            .lineLimit(1)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Zum Tab wechseln"))

            if tab.hasVideo {
                Button { state.togglePictureInPicture(tab) } label: {
                    Image(systemName: tab.isInPictureInPicture ? "pip.exit" : "pip.enter")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(ChromeButtonStyle(isActive: tab.isInPictureInPicture))
                .help(tab.isInPictureInPicture
                      ? String(localized: "Video zurück in die Seite")
                      : String(localized: "Bild-in-Bild: Video schwebt über allen Fenstern (⇧⌘P)"))
                .accessibilityLabel(String(localized: "Bild-in-Bild"))
            }
            Button { tab.toggleMediaPlayback() } label: {
                Image(systemName: tab.isPlayingMedia ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(ChromeButtonStyle())
            .help(tab.isPlayingMedia ? String(localized: "Pause") : String(localized: "Weiter abspielen"))
            .accessibilityLabel(tab.isPlayingMedia ? String(localized: "Pause") : String(localized: "Abspielen"))
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                .fill(Theme.raisedFill.opacity(isHovering ? 0.9 : 0.55))
        )
        .onHover { isHovering = $0 }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
