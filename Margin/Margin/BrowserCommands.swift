import SwiftUI

struct BrowserStateFocusedKey: FocusedValueKey {
    typealias Value = BrowserState
}

extension FocusedValues {
    /// The state of the key browser window; menu commands act on it.
    var browserState: BrowserState? {
        get { self[BrowserStateFocusedKey.self] }
        set { self[BrowserStateFocusedKey.self] = newValue }
    }
}

/// Menu bar commands and keyboard shortcuts.
struct BrowserCommands: Commands {
    @FocusedValue(\.browserState) private var state
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SecurityPreferences.httpsOnlyKey) private var httpsOnlyEverywhere = SecurityPreferences.httpsOnlyDefault
    @AppStorage(BrowserState.sleepAfterKey) private var sleepAfterMinutes = 30
    @AppStorage(CookieBanner.automaticKey) private var cookieAutomatic = CookieBanner.Automatic.off
    @AppStorage(AppearanceMode.key) private var appearance = AppearanceMode.system

    var body: some Commands {
        // Settings open inside the browser window, not as a window of their own.
        CommandGroup(replacing: .appSettings) {
            Button("Einstellungen …") {
                if let state {
                    state.showsSettings = true
                } else {
                    BrowserState.opensSettingsOnLaunch = true
                    openWindow(id: MarginApp.browserWindowID)
                }
            }
            .keyboardShortcut(",")
        }

        CommandGroup(replacing: .newItem) {
            Button("Neuer Tab") { state?.newTab() }
                .keyboardShortcut("t")
            Button("Neuer Tor-Tab") { state?.openTorTab() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!(state?.canOpenTorTab ?? false))
            Button("Neuer Inkognito-Tab") { state?.openIncognitoTab() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(state == nil)
            Button("Neue Tor-Identität") {
                Task { try? await state?.torService.requestNewIdentity() }
            }
            .disabled(state?.torService.status.socksPort == nil)
            Button("Neues Fenster") { openWindow(id: MarginApp.browserWindowID) }
                .keyboardShortcut("n")
            Divider()
            Button("Adresse öffnen …") { state?.focusAddressBar() }
                .keyboardShortcut("l")
                .disabled(state == nil)
            Divider()
            // Listed before the system "Close" item, so ⌘W closes the tab, not the window.
            Button("Tab schließen") { state?.closeSelectedTab() }
                .keyboardShortcut("w")
                .disabled(state == nil)
        }

        CommandGroup(before: .toolbar) {
            Button("Neu laden") { state?.selectedTab?.reload() }
                .keyboardShortcut("r")
                .disabled(state?.selectedTab?.isBlank ?? true)
            Button("Zurück") { state?.selectedTab?.goBack() }
                .keyboardShortcut("[")
                .disabled(!(state?.selectedTab?.canGoBack ?? false))
            Button("Vor") { state?.selectedTab?.goForward() }
                .keyboardShortcut("]")
                .disabled(!(state?.selectedTab?.canGoForward ?? false))
            Divider()
            Button(state?.isSidebarVisible == false ? "Seitenleiste einblenden" : "Seitenleiste ausblenden") {
                state?.isSidebarVisible.toggle()
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            .disabled(state == nil)
            if MarginAds.isAvailable {
                Button(state?.isAdSlotEnabled == true ? "Margin-Fläche ausblenden" : "Margin-Fläche einblenden") {
                    state?.isAdSlotEnabled.toggle()
                }
                .disabled(state == nil || !MarginAds.shared.placement.includesSidebar)
            }
            Button(state?.isCompact == true ? "Kompaktmodus beenden" : "Kompaktmodus") {
                withAnimation(.easeOut(duration: 0.2)) { state?.isCompact.toggle() }
            }
            .keyboardShortcut("k", modifiers: [.command, .control])
            .disabled(state == nil)
            Button(state?.splitPair == nil ? "Geteilte Ansicht" : "Geteilte Ansicht beenden") {
                state?.toggleSplitView()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(state?.selectedTab == nil)
            Divider()
            Button("Vergrößern") { state?.selectedTab?.zoom(by: 1) }
                .keyboardShortcut("+")
                .disabled(!(state?.selectedTab?.canZoom ?? false))
            Button("Verkleinern") { state?.selectedTab?.zoom(by: -1) }
                .keyboardShortcut("-")
                .disabled(!(state?.selectedTab?.canZoom ?? false))
            Button("Originalgröße") { state?.selectedTab?.resetZoom() }
                .keyboardShortcut("0")
                .disabled(!(state?.selectedTab?.canZoom ?? false))
            Divider()
            Button("Cookie-Banner ablehnen") {
                if let tab = state?.selectedTab { Task { await tab.answerCookieBanner(.reject) } }
            }
            .disabled(state?.selectedTab?.isBlank ?? true)
            Button("Cookie-Banner annehmen") {
                if let tab = state?.selectedTab { Task { await tab.answerCookieBanner(.accept) } }
            }
            .disabled(state?.selectedTab?.isBlank ?? true)
            Picker("Cookie-Banner automatisch", selection: $cookieAutomatic) {
                Text("Aus (nur auf Klick)").tag(CookieBanner.Automatic.off)
                Text("Immer ablehnen").tag(CookieBanner.Automatic.reject)
                Text("Immer annehmen").tag(CookieBanner.Automatic.accept)
            }
            Picker("Tabs schlafen legen", selection: $sleepAfterMinutes) {
                Text("Nie").tag(0)
                Text("Nach 15 Minuten").tag(15)
                Text("Nach 30 Minuten").tag(30)
                Text("Nach 1 Stunde").tag(60)
                Text("Nach 4 Stunden").tag(240)
            }
            Divider()
            // Tor tabs always warn before plain HTTP; this extends it to normal tabs.
            Toggle("Vor unverschlüsselten Seiten warnen", isOn: $httpsOnlyEverywhere)
            Divider()
        }

        CommandGroup(after: .toolbar) {
            Picker("Darstellung", selection: $appearance) {
                ForEach(AppearanceMode.allCases) { Text($0.name).tag($0) }
            }
        }

        CommandMenu("Werkzeuge") {
            translateItem
            Button("Element ausblenden …") { state?.selectedTab?.startPickingElement() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(state?.selectedTab?.url == nil)
            Button(state?.mediaTab?.isInPictureInPicture == true || state?.selectedTab?.isInPictureInPicture == true
                   ? "Bild-in-Bild beenden" : "Bild-in-Bild") {
                if let state, let tab = state.selectedTab?.hasVideo == true ? state.selectedTab : state.mediaTab {
                    state.togglePictureInPicture(tab)
                }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(!(state?.selectedTab?.hasVideo ?? false) && !(state?.mediaTab?.hasVideo ?? false))
            Divider()
            Button("PDF bearbeiten") { state?.selectedTab?.openPDFEditor() }
                .disabled(!(state?.selectedTab.map { $0.isPDF && $0.pdfEditor == nil } ?? false))
            Divider()
            if let state {
                Button("Bildschirmfoto: sichtbarer Teil") { Capture.screenshot(.visiblePage, state: state) }
                    .keyboardShortcut("4", modifiers: [.command, .option, .shift])
                    .disabled(!hasPage)
                Button("Bildschirmfoto: ganze Seite") { Capture.screenshot(.fullPage, state: state) }
                    .disabled(!hasPage)
                Button("Bildschirmfoto: Bereich …") { Capture.screenshot(.area, state: state) }
                    .keyboardShortcut("5", modifiers: [.command, .option, .shift])
                    .disabled(!hasPage)
                Button("Bildschirmfoto: ganzes Fenster") { Capture.screenshot(.window, state: state) }
                Divider()
                if Recorder.shared.isRecording {
                    Button("Aufnahme beenden") { Recorder.shared.stop() }
                        .keyboardShortcut(".", modifiers: [.command, .option])
                } else {
                    Button("Aufnahme: nur die Seite") { Recorder.shared.record(.page, state: state) }
                        .disabled(!Recorder.isSupported || !hasPage)
                    Button("Aufnahme: Bereich …") { Recorder.shared.record(.area, state: state) }
                        .disabled(!Recorder.isSupported || !hasPage)
                    Button("Aufnahme: ganzes Fenster") { Recorder.shared.record(.window, state: state) }
                        .disabled(!Recorder.isSupported)
                }
            }
        }

        CommandGroup(before: .windowList) {
            Button("Nächster Tab") { state?.selectAdjacentTab(offset: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Vorheriger Tab") { state?.selectAdjacentTab(offset: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Divider()
            Button("Nächster Arbeitsbereich") { state?.switchWorkspace(offset: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .control])
            Button("Vorheriger Arbeitsbereich") { state?.switchWorkspace(offset: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .control])
            Button("Neuer Arbeitsbereich") { _ = state?.addWorkspace() }
                .disabled(state == nil)
            Divider()
        }
    }

    private var hasPage: Bool {
        guard let tab = state?.selectedTab else { return false }
        return !tab.isBlank && tab.pdfEditor == nil
    }

    @ViewBuilder
    private var translateItem: some View {
        let tab = state?.selectedTab
        switch tab?.translation {
        case .translated?:
            Button("Original anzeigen") { tab?.showOriginal() }
                .keyboardShortcut("t", modifiers: [.command, .control])
        default:
            Button("Seite übersetzen") { tab?.requestTranslation() }
                .keyboardShortcut("t", modifiers: [.command, .control])
                .disabled(tab?.translation.source == nil
                          || { if case .translating? = tab?.translation { return true }; return false }())
        }
    }
}
