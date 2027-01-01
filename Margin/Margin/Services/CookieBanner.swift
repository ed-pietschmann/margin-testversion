import Foundation
import WebKit

/// Answers cookie banners when the user asks for it, never on its own. Knows the common
/// consent tools (OneTrust, Cookiebot, Usercentrics, Didomi, consentmanager, Klaro) and
/// otherwise clicks a "reject"/"accept" button inside a cookie dialog. Automatic answers
/// happen only after the user turned them on: for all sites, or rejecting on single sites.
enum CookieBanner {
    static let functionName = "__marginCookieAnswer"
    private static let alwaysKey = "CookieBanner.alwaysRejectHosts"
    /// UserDefaults key of the app-wide automatic answer (`Automatic.rawValue`).
    static let automaticKey = "CookieBanner.automatic"

    /// The answer given to a banner. The raw value is passed to the page script.
    enum Action: String {
        case reject, accept
    }

    /// What Margin does with banners on its own. Off unless the user picks otherwise.
    enum Automatic: String, CaseIterable, Identifiable {
        case off, reject, accept
        var id: String { rawValue }
    }

    static var automatic: Automatic {
        Automatic(rawValue: UserDefaults.standard.string(forKey: automaticKey) ?? "") ?? .off
    }

    /// The answer to give without a click on this page, if the user asked for one.
    /// Rejecting a single site wins over accepting everywhere. Tor tabs never accept on
    /// their own: there the automatic answer is always a rejection.
    static func automaticAction(host: String?, kind: TabKind) -> Action? {
        if kind.allowsPersistence && isAlways(host) { return .reject }
        switch automatic {
        case .off: return nil
        case .reject: return .reject
        case .accept: return kind.isTor ? .reject : .accept
        }
    }

    /// Hosts whose banner is rejected automatically, because the user asked for it there.
    static var alwaysRejectHosts: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: alwaysKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: alwaysKey) }
    }

    static func isAlways(_ host: String?) -> Bool {
        guard let host = ContentBlocker.normalizedHost(host) else { return false }
        return alwaysRejectHosts.contains(host)
    }

    static func setAlways(_ always: Bool, host: String?) {
        guard let host = ContentBlocker.normalizedHost(host) else { return }
        if always { alwaysRejectHosts.insert(host) } else { alwaysRejectHosts.remove(host) }
    }

    /// Installed in every frame of the page world (consent tools live there). It only acts
    /// when called; frames are reached with a postMessage token.
    static let script = WKUserScript(
        source: """
        (() => {
          if (window.\(functionName)) return;
          const TOKEN = "margin-cookie-answer-v2:";
          const container = /cookie|consent|cmp|gdpr|dsgvo|privacy|datenschutz|didomi|onetrust|usercentrics|cookiebot|banner|notice/i;
          const rejectWords = /^(alle ablehnen|alles ablehnen|ablehnen|alle cookies ablehnen|nur notwendige( cookies)?( akzeptieren| erlauben| zulassen)?|nur erforderliche( cookies)?|nur essenzielle( cookies)?|nicht einverstanden|optionale cookies ablehnen|reject all|reject|reject all cookies|decline|decline all|deny|deny all|only necessary|necessary only|use necessary cookies only|refuse all|continue without accepting|tout refuser|rifiuta tutto|rechazar todo|alles weigeren)$/i;
          const acceptWords = /^(alle akzeptieren|alles akzeptieren|akzeptieren|alle cookies akzeptieren|cookies akzeptieren|akzeptieren und schließen|akzeptieren und weiter|alle zulassen|alle cookies zulassen|cookies zulassen|alle erlauben|alle cookies erlauben|zustimmen|allen zustimmen|zustimmen und weiter|ich stimme zu|einverstanden|ich bin einverstanden|annehmen|alle annehmen|accept|accept all|accept all cookies|accept cookies|allow all|allow all cookies|allow cookies|agree|i agree|agree and continue|ok|got it|tout accepter|accepter|accetta tutto|accetta|aceptar todo|aceptar|alles accepteren|accepteren)$/i;
          const tryAll = (fns) => fns.some((fn) => { try { return fn() === true; } catch (e) { return false; } });
          const apis = (accept) => tryAll([
            () => { const f = window.OneTrust && (accept ? OneTrust.AllowAll : OneTrust.RejectAll); if (f) { f.call(OneTrust); return true; } },
            () => { if (window.Cookiebot && Cookiebot.submitCustomConsent) { Cookiebot.submitCustomConsent(accept, accept, accept); if (Cookiebot.hide) Cookiebot.hide(); return true; } },
            () => { const f = window.UC_UI && (accept ? UC_UI.acceptAllConsents : UC_UI.denyAllConsents); if (f) { f.call(UC_UI); if (UC_UI.closeCMP) UC_UI.closeCMP(); return true; } },
            () => { const f = window.Didomi && (accept ? Didomi.setUserAgreeToAll : Didomi.setUserDisagreeToAll); if (f) { f.call(Didomi); return true; } },
            () => { if (typeof window.__cmp === "function" && document.getElementById("cmpbox")) { __cmp("setConsent", accept ? 1 : 0); return true; } },
            () => { if (window.klaro && klaro.getManager) { const m = klaro.getManager(); m.changeAll(accept); m.saveAndApplyConsents(); return true; } },
          ]);
          const insideDialog = (el) => {
            for (let node = el, depth = 0; node && depth < 12; node = node.parentElement, depth++) {
              const marker = (node.id || "") + " " + (typeof node.className === "string" ? node.className : "") + " " + (node.getAttribute && (node.getAttribute("aria-label") || "") || "");
              if (container.test(marker) || (node.getAttribute && node.getAttribute("role") === "dialog")) return true;
            }
            return false;
          };
          const button = (words) => {
            for (const el of document.querySelectorAll('button, [role="button"], a, input[type="button"], input[type="submit"]')) {
              const text = (el.innerText || el.value || el.getAttribute("aria-label") || "").trim().replace(/\\s+/g, " ");
              if (!text || text.length > 45 || !words.test(text)) continue;
              const rect = el.getBoundingClientRect();
              if (rect.width === 0 || rect.height === 0 || !insideDialog(el)) continue;
              el.click();
              return true;
            }
            return false;
          };
          const run = (action) => {
            const accept = action === "accept";
            // The site's own button first: it closes the dialog the way the site expects.
            const done = button(accept ? acceptWords : rejectWords) || apis(accept);
            for (let i = 0; i < window.frames.length; i++) {
              try { window.frames[i].postMessage(TOKEN + (accept ? "accept" : "reject"), "*"); } catch (e) {}
            }
            return done;
          };
          Object.defineProperty(window, "\(functionName)", { value: run, configurable: false, writable: false });
          window.addEventListener("message", (event) => {
            if (typeof event.data === "string" && event.data.startsWith(TOKEN)) run(event.data.slice(TOKEN.length));
          });
        })();
        """,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: false,
        in: .page
    )
}
