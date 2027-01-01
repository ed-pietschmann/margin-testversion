import NaturalLanguage
import SwiftUI
import Translation
import WebKit

/// When Margin offers to translate pages. Translation runs on this Mac with Apple's
/// translation models; the page text is not sent anywhere.
enum TranslationMode: String, CaseIterable, Identifiable {
    case off, button, automatic

    static let key = "Translation.mode"
    static let targetKey = "Translation.target"
    static let alwaysKey = "Translation.alwaysLanguages"

    /// Languages offered in the pickers, besides whatever was detected.
    static let commonLanguages = ["ar", "cs", "da", "de", "el", "en", "es", "fi", "fr", "he", "hi", "hu", "id",
                                  "it", "ja", "ko", "nb", "nl", "pl", "pt", "ro", "ru", "sv", "th", "tr", "uk",
                                  "vi", "zh"]

    /// Pages in these languages are translated as soon as they load, whatever the mode.
    static func alwaysTranslates(_ code: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: alwaysKey) ?? []).contains(code)
    }

    static func setAlwaysTranslates(_ code: String, _ on: Bool) {
        var list = Set(UserDefaults.standard.stringArray(forKey: alwaysKey) ?? [])
        if on { list.insert(code) } else { list.remove(code) }
        UserDefaults.standard.set(list.sorted(), forKey: alwaysKey)
    }
    var id: String { rawValue }

    var name: String {
        switch self {
        case .off: String(localized: "Aus")
        case .button: String(localized: "Auf Knopfdruck")
        case .automatic: String(localized: "Automatisch")
        }
    }

    static var current: TranslationMode {
        TranslationMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .button
    }

    /// Apple's translation framework needs macOS 15.
    static var isSupported: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }
}

/// Where a page's translation stands.
enum TranslationStatus: Equatable {
    case none
    /// The page is in another language; `source` is a BCP 47 code like "en".
    case offered(source: String)
    case translating(source: String, progress: Double)
    case translated(source: String)
    case failed(source: String, message: String)

    var source: String? {
        switch self {
        case .none: nil
        case .offered(let s), .translating(let s, _), .translated(let s), .failed(let s, _): s
        }
    }

    /// Translating right now or already translated.
    var isActive: Bool {
        switch self {
        case .translating, .translated: true
        default: false
        }
    }

    /// "Englisch" for "en".
    static func languageName(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code) ?? code
    }
}

/// Scripts in Margin's own world that read and replace the page's visible text.
enum PageTranslatorScript {
    /// Shared helpers in Margin's own script world: the text filter and the state.
    private static let prelude = """
    const state = window.__marginTx || (window.__marginTx = {
      nodes: [], originals: new Map(), written: new WeakMap(), observer: null, timer: null
    });
    const skip = new Set(["SCRIPT","STYLE","NOSCRIPT","CODE","PRE","TEXTAREA","INPUT","SELECT","SVG","MATH","KBD","SAMP"]);
    const worth = (node) => {
      const text = node.nodeValue;
      if (!text || text.trim().length < 2 || !/\\p{L}/u.test(text)) return false;
      for (let el = node.parentElement; el; el = el.parentElement) {
        if (skip.has(el.tagName) || el.isContentEditable || el.getAttribute("translate") === "no"
            || el.classList.contains("notranslate")) return false;
      }
      return true;
    };
    const gather = (onlyNew) => {
      const found = [];
      if (!document.body) return found;
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
        acceptNode: (node) => (onlyNew && state.originals.has(node)) || !worth(node)
          ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
      });
      while (walker.nextNode() && found.length < 4000) found.push(walker.currentNode);
      return found;
    };
    """

    /// Collects text nodes worth translating and remembers them for `apply` and `restore`.
    static let collect = """
    (() => {
    \(prelude)
      state.nodes = [];
      const texts = [];
      for (const node of gather(false)) {
        if (!state.originals.has(node)) state.originals.set(node, node.nodeValue);
        state.nodes.push(node);
        texts.push(state.originals.get(node).trim());
      }
      return texts;
    })()
    """

    /// Text that appeared or changed since the translation (hover cards, menus, lazy parts).
    /// Returns the index the new nodes start at, for `apply`.
    static let collectNew = """
    (() => {
    \(prelude)
      const start = state.nodes.length;
      const texts = [];
      for (const node of gather(true)) {
        state.originals.set(node, node.nodeValue);
        state.nodes.push(node);
        texts.push(node.nodeValue.trim());
      }
      return { start, texts };
    })()
    """

    /// Watches the page after a translation and reports new text, at most every 400 ms.
    /// Margin's own writes are recognised and ignored; text the page rewrites is taken again.
    static let watch = """
    (() => {
    \(prelude)
      if (state.observer) return true;
      const report = () => {
        if (state.timer) return;
        state.timer = setTimeout(() => {
          state.timer = null;
          window.webkit.messageHandlers.\(messageName).postMessage(true);
        }, 400);
      };
      state.observer = new MutationObserver((records) => {
        for (const record of records) {
          if (record.type === "characterData") {
            const node = record.target;
            if (state.originals.has(node)) {
              if (state.written.get(node) === node.nodeValue) continue;
              state.originals.delete(node);
            }
            if (worth(node)) { report(); return; }
          } else if (record.addedNodes.length) {
            report(); return;
          }
        }
      });
      state.observer.observe(document.body, { childList: true, subtree: true, characterData: true });
      return true;
    })()
    """

    /// Name of the script message the watcher sends.
    static let messageName = "marginTranslate"

    /// Writes translations for nodes `start ..< start + texts.length`, keeping the spacing.
    static let apply = """
    const state = window.__marginTx;
    if (!state) return false;
    texts.forEach((text, i) => {
      const node = state.nodes[start + i];
      if (!node) return;
      const original = state.originals.get(node) || node.nodeValue;
      const lead = original.match(/^\\s*/)[0], trail = original.match(/\\s*$/)[0];
      node.nodeValue = lead + text + trail;
      state.written.set(node, node.nodeValue);
    });
    return true;
    """

    static let restore = """
    (() => {
      const state = window.__marginTx;
      if (!state) return;
      if (state.observer) { state.observer.disconnect(); state.observer = null; }
      if (state.timer) { clearTimeout(state.timer); state.timer = null; }
      for (const [node, text] of state.originals) node.nodeValue = text;
      state.originals = new Map();
    })()
    """

    /// The page's declared language and a sample of its text, for language detection.
    static let sample = """
    (() => ({
      lang: (document.documentElement.lang || "").toLowerCase(),
      text: (document.body ? document.body.innerText : "").slice(0, 3000)
    }))()
    """
}

extension BrowserTab {
    /// The language pages are translated into: the user's pick, else the Mac's own.
    static var translationTarget: Locale.Language {
        if let code = UserDefaults.standard.string(forKey: TranslationMode.targetKey), !code.isEmpty {
            return Locale.Language(identifier: code)
        }
        return Locale.current.language
    }

    static var translationTargetCode: String { translationTarget.languageCode?.identifier ?? "de" }

    /// Looks at the loaded page's language and offers (or starts) a translation.
    /// Online translation is for normal tabs only; private and Tor tabs never send page text.
    var mayTranslateOnline: Bool {
        OnlineTranslator.isEnabled && kind.allowsPersistence
    }

    func detectPageLanguage() {
        guard TranslationMode.current != .off, TranslationMode.isSupported || mayTranslateOnline else { return }
        webView.evaluateJavaScript(PageTranslatorScript.sample, in: nil, in: .defaultClient) { [weak self] result in
            guard let self, let dict = try? result.get() as? [String: Any] else { return }
            let text = dict["text"] as? String ?? ""
            let declared = (dict["lang"] as? String ?? "").split(separator: "-").first.map(String.init)
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(text)
            let detected = text.count > 80 ? recognizer.dominantLanguage?.rawValue : nil
            guard let source = (detected ?? declared).flatMap({ $0.split(separator: "-").first.map(String.init) }),
                  !source.isEmpty,
                  source != Self.translationTargetCode else { return }
            self.detectedLanguage = source
            Task { await self.offerTranslation(from: source) }
        }
    }

    /// Picks the route: online first in normal tabs (fast, no download), on the Mac in private
    /// and Tor tabs or when online is switched off. Automatic mode never starts a download.
    private func offerTranslation(from source: String, start: Bool? = nil) async {
        var installed = false
        var supported = false
        if #available(macOS 15, *) {
            let status = await LanguageAvailability().status(from: Locale.Language(identifier: source),
                                                              to: Self.translationTarget)
            installed = status == .installed
            supported = status == .supported
        }
        localPackInstalled = installed
        if mayTranslateOnline {
            translatesOnline = true
            translationNeedsDownload = false
        } else if installed {
            translatesOnline = false
            translationNeedsDownload = false
        } else if supported {
            translatesOnline = false
            translationNeedsDownload = true
        } else {
            return
        }
        translation = .offered(source: source)
        let automatic = TranslationMode.current == .automatic || TranslationMode.alwaysTranslates(source)
        if start ?? automatic, !translationNeedsDownload || start == true { requestTranslation() }
    }

    /// The user corrected the page's language. Re-translates if the page was translated.
    func setTranslationSource(_ code: String) {
        let wasTranslated = translation.isActive
        if wasTranslated { restoreOriginalText() }
        translationSourceIsManual = code != detectedLanguage
        Task { await offerTranslation(from: code, start: wasTranslated) }
    }

    /// The user picked another target language. Re-translates if the page was translated.
    func setTranslationTarget(_ code: String) {
        UserDefaults.standard.set(code, forKey: TranslationMode.targetKey)
        guard let source = translation.source else { return }
        let wasTranslated = translation.isActive
        if wasTranslated { restoreOriginalText() }
        Task { await offerTranslation(from: source, start: wasTranslated) }
    }

    private func restoreOriginalText() {
        webView.evaluateJavaScript(PageTranslatorScript.restore, in: nil, in: .defaultClient) { _ in }
    }

    /// Asks the page view's translation host to start.
    func requestTranslation() {
        guard let source = translation.source else { return }
        translation = .translating(source: source, progress: 0)
        if translatesOnline {
            Task { await translateOnline(source: source) }
        } else {
            translationRequest += 1
        }
    }

    /// Sends the page's text to the online translator in batches and writes the results back.
    private func translateOnline(source: String) async {
        let target = Self.translationTargetCode
        let named = translationSourceIsManual ? source : nil
        do {
            let collected = try await webView.evaluateJavaScript(PageTranslatorScript.collect, contentWorld: .defaultClient)
            let texts = collected as? [String] ?? []
            let chunk = 360
            for start in stride(from: 0, to: texts.count, by: chunk) {
                // Stop if the user went back to the original or left the page meanwhile.
                guard case .translating = translation else { return }
                let slice = Array(texts[start ..< min(start + chunk, texts.count)])
                let translated = try await OnlineTranslator.translate(slice, from: named, to: target)
                _ = try await webView.callAsyncJavaScript(PageTranslatorScript.apply,
                                                          arguments: ["start": start, "texts": translated],
                                                          contentWorld: .defaultClient)
                translation = .translating(source: source, progress: Double(start + slice.count) / Double(texts.count))
            }
            translation = .translated(source: source)
            startWatchingPage()
        } catch {
            // Online is gone or refused: fall back to the Mac if the language is already there.
            if localPackInstalled, TranslationMode.isSupported, case .translating = translation {
                translatesOnline = false
                translation = .translating(source: source, progress: 0)
                translationRequest += 1
            } else {
                translation = .failed(source: source, message: error.localizedDescription)
            }
        }
    }

    /// Puts the original text back.
    func showOriginal() {
        guard let source = translation.source else { return }
        webView.evaluateJavaScript(PageTranslatorScript.restore, in: nil, in: .defaultClient) { _ in }
        translation = .offered(source: source)
    }

    @available(macOS 15, *)
    func translatePage(using session: TranslationSession) async {
        guard let source = translation.source else { return }
        if nextLocalRunIsIncremental {
            nextLocalRunIsIncremental = false
            await translateNewContentLocally(using: session)
            return
        }
        do {
            try await session.prepareTranslation()
            let collected = try await webView.evaluateJavaScript(PageTranslatorScript.collect, contentWorld: .defaultClient)
            let texts = collected as? [String] ?? []
            guard !texts.isEmpty else { translation = .translated(source: source); startWatchingPage(); return }
            let chunk = 40
            for start in stride(from: 0, to: texts.count, by: chunk) {
                let slice = Array(texts[start ..< min(start + chunk, texts.count)])
                let requests = slice.enumerated().map {
                    TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
                }
                let responses = try await session.translations(from: requests)
                var translated = slice
                for response in responses {
                    if let id = response.clientIdentifier, let index = Int(id) { translated[index] = response.targetText }
                }
                _ = try await webView.callAsyncJavaScript(PageTranslatorScript.apply,
                                                          arguments: ["start": start, "texts": translated],
                                                          contentWorld: .defaultClient)
                translation = .translating(source: source, progress: Double(start + slice.count) / Double(texts.count))
            }
            translation = .translated(source: source)
            startWatchingPage()
        } catch {
            translation = .failed(source: source, message: String(localized: "Übersetzung nicht möglich: \(error.localizedDescription)"))
        }
    }

    @available(macOS 15, *)
    private func translateNewContentLocally(using session: TranslationSession) async {
        defer { finishNewContent() }
        guard let (start, texts) = await collectNewContent() else { return }
        let requests = texts.enumerated().map {
            TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
        }
        guard let responses = try? await session.translations(from: requests) else { return }
        var translated = texts
        for response in responses {
            if let id = response.clientIdentifier, let index = Int(id) { translated[index] = response.targetText }
        }
        await applyNewContent(start: start, texts: translated)
    }
}

// MARK: - Text that appears after the translation

extension BrowserTab {
    /// Watches the translated page so hover cards, menus and lazily loaded parts follow.
    func startWatchingPage() {
        webView.evaluateJavaScript(PageTranslatorScript.watch, in: nil, in: .defaultClient) { _ in }
    }

    /// Called by the page watcher. Translates only what is new, quietly, without the ring.
    func translateNewContent() {
        guard case .translated(let source) = translation else { return }
        if isTranslatingNewContent { hasMoreNewContent = true; return }
        isTranslatingNewContent = true
        if translatesOnline {
            Task {
                defer { finishNewContent() }
                guard let (start, texts) = await collectNewContent() else { return }
                let named = translationSourceIsManual ? source : nil
                guard let translated = try? await OnlineTranslator.translate(texts, from: named,
                                                                             to: Self.translationTargetCode) else { return }
                await applyNewContent(start: start, texts: translated)
            }
        } else {
            nextLocalRunIsIncremental = true
            translationRequest += 1
        }
    }

    fileprivate func collectNewContent() async -> (Int, [String])? {
        guard let result = try? await webView.evaluateJavaScript(PageTranslatorScript.collectNew,
                                                                 contentWorld: .defaultClient) as? [String: Any],
              let start = result["start"] as? Int,
              let texts = result["texts"] as? [String], !texts.isEmpty else { return nil }
        return (start, texts)
    }

    fileprivate func applyNewContent(start: Int, texts: [String]) async {
        // The user may have gone back to the original meanwhile.
        guard case .translated = translation else { return }
        _ = try? await webView.callAsyncJavaScript(PageTranslatorScript.apply,
                                                   arguments: ["start": start, "texts": texts],
                                                   contentWorld: .defaultClient)
    }

    fileprivate func finishNewContent() {
        isTranslatingNewContent = false
        if hasMoreNewContent {
            hasMoreNewContent = false
            translateNewContent()
        }
    }
}

/// Runs translations for a tab. Apple's framework hands out sessions only through a SwiftUI
/// modifier, and may ask to download a language first; that dialog appears over the page.
@available(macOS 15, *)
struct TranslationHost: ViewModifier {
    let tab: BrowserTab
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .translationTask(configuration) { session in
                await tab.translatePage(using: session)
            }
            .onChange(of: tab.translationRequest) {
                guard let source = tab.translation.source else { return }
                let language = Locale.Language(identifier: source)
                if configuration?.source == language {
                    configuration?.invalidate()
                } else {
                    configuration = .init(source: language, target: BrowserTab.translationTarget)
                }
            }
    }
}

extension View {
    /// Lets the tab's page be translated (macOS 15 and later).
    @ViewBuilder
    func pageTranslation(for tab: BrowserTab) -> some View {
        if #available(macOS 15, *) {
            modifier(TranslationHost(tab: tab))
        } else {
            self
        }
    }
}

/// Top bar button for the page in front. Its look shows the state (offered, running,
/// translated); a click opens the details: languages, route, and the actions.
struct TranslateButton: View {
    let tab: BrowserTab
    @State private var isShowingDetails = false

    var body: some View {
        if tab.translation != .none {
            Button { isShowingDetails.toggle() } label: { icon }
                .buttonStyle(ChromeButtonStyle(isActive: isTranslated))
                .help(helpText)
                .accessibilityLabel(isTranslated ? String(localized: "Übersetzt") : String(localized: "Seite übersetzen"))
                .popover(isPresented: $isShowingDetails, arrowEdge: .bottom) {
                    TranslationDetails(tab: tab)
                }
        }
    }

    private var isTranslated: Bool {
        if case .translated = tab.translation { return true }
        return false
    }

    @ViewBuilder
    private var icon: some View {
        if case .translating(_, let progress) = tab.translation {
            ProgressView(value: progress)
                .progressViewStyle(.circular)
                .controlSize(.small)
        } else {
            Image(systemName: "translate")
                .font(.system(size: 14, weight: isTranslated ? .semibold : .medium))
                .overlay(alignment: .bottomTrailing) {
                    if case .failed = tab.translation {
                        badge("exclamationmark.circle.fill", Theme.warning)
                    } else if tab.translationNeedsDownload {
                        badge("arrow.down.circle.fill", Theme.secondaryLabel)
                    }
                }
        }
    }

    private func badge(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(color)
            .background(Circle().fill(Theme.background))
            .offset(x: 4, y: 3)
    }

    private var helpText: String {
        guard let source = tab.translation.source else { return "" }
        let from = TranslationStatus.languageName(source)
        let to = TranslationStatus.languageName(BrowserTab.translationTargetCode)
        switch tab.translation {
        case .translated: return String(localized: "Übersetzt: \(from) → \(to)")
        case .translating: return String(localized: "Wird übersetzt …")
        case .failed(_, let message): return message
        default: return String(localized: "Seite übersetzen: \(from) → \(to)")
        }
    }
}

/// The popover behind the translate button.
private struct TranslationDetails: View {
    let tab: BrowserTab
    @State private var always = false

    private var source: String { tab.translation.source ?? "en" }
    private var target: String { BrowserTab.translationTargetCode }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Seite übersetzen")
                .font(Theme.font(13, weight: .semibold))

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Von").foregroundStyle(Theme.secondaryLabel)
                    languagePicker(selection: Binding(get: { source }, set: { tab.setTranslationSource($0) }),
                                   extra: [source, tab.detectedLanguage].compactMap { $0 },
                                   marking: tab.detectedLanguage)
                }
                GridRow {
                    Text("Nach").foregroundStyle(Theme.secondaryLabel)
                    languagePicker(selection: Binding(get: { target }, set: { tab.setTranslationTarget($0) }),
                                   extra: [target], marking: nil)
                }
            }
            .font(Theme.font(12))

            route
            if case .failed(_, let message) = tab.translation {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.font(11))
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("\(TranslationStatus.languageName(source)) immer übersetzen", isOn: $always)
                .toggleStyle(.checkbox)
                .font(Theme.font(12))
                .onChange(of: always) { TranslationMode.setAlwaysTranslates(source, always) }

            Divider()

            HStack {
                if tab.translation.isActive {
                    Button("Original anzeigen") { tab.showOriginal() }
                }
                Spacer()
                switch tab.translation {
                case .translating(_, let progress):
                    ProgressView(value: progress).frame(width: 110)
                case .translated:
                    EmptyView()
                default:
                    Button("Übersetzen") { tab.requestTranslation() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.regular)
        }
        .padding(14)
        .frame(width: 300)
        .onAppear { always = TranslationMode.alwaysTranslates(source) }
        .onChange(of: source) { always = TranslationMode.alwaysTranslates(source) }
    }

    /// Where the text goes, in plain words.
    @ViewBuilder
    private var route: some View {
        let (symbol, text): (String, String) = {
            if tab.translatesOnline {
                return ("globe", String(localized: "Online über Google, schnell"))
            } else if tab.translationNeedsDownload {
                return ("arrow.down.circle", String(localized: "Auf diesem Mac. macOS lädt dafür einmal das Sprachpaket \(TranslationStatus.languageName(source))."))
            } else {
                return ("lock", String(localized: tab.kind.allowsPersistence
                    ? "Auf diesem Mac, der Text bleibt hier"
                    : "Auf diesem Mac: private Tabs übersetzen nie online"))
            }
        }()
        Label(text, systemImage: symbol)
            .font(Theme.font(11))
            .foregroundStyle(Theme.secondaryLabel)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func languagePicker(selection: Binding<String>, extra: [String], marking: String?) -> some View {
        let codes = Set(TranslationMode.commonLanguages + extra)
            .sorted { TranslationStatus.languageName($0).localizedCompare(TranslationStatus.languageName($1)) == .orderedAscending }
        return Picker("", selection: selection) {
            ForEach(codes, id: \.self) { code in
                Text(code == marking
                     ? String(localized: "\(TranslationStatus.languageName(code)) (erkannt)")
                     : TranslationStatus.languageName(code))
                    .tag(code)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
