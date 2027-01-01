import Foundation
import WebKit

// Small page tools that work by click, with keyboard shortcuts only as an extra:
// tracking-free links, the privacy signal, per-site zoom, hiding elements, and media control.

// MARK: - Preferences

enum PrivacyPreferences {
    static let stripTrackingKey = "Privacy.stripTrackingParameters"
    static let globalPrivacyControlKey = "Privacy.globalPrivacyControl"

    /// Removes click-tracking additions (utm_…, fbclid, gclid …) from addresses. On by default.
    static var stripsTracking: Bool {
        UserDefaults.standard.object(forKey: stripTrackingKey) as? Bool ?? true
    }

    /// Tells sites that the user objects to their data being sold or shared (GPC). On by default.
    static var sendsGlobalPrivacyControl: Bool {
        UserDefaults.standard.object(forKey: globalPrivacyControlKey) as? Bool ?? true
    }
}

/// Which media may start without a click. Applies to tabs opened afterwards.
enum AutoplayPolicy: String, CaseIterable, Identifiable {
    case all, muted, none
    static let key = "Media.autoplay"
    var id: String { rawValue }

    static var current: AutoplayPolicy {
        UserDefaults.standard.string(forKey: key).flatMap(AutoplayPolicy.init(rawValue:)) ?? .muted
    }

    var name: String {
        switch self {
        case .all: String(localized: "Immer erlauben")
        case .muted: String(localized: "Nur ohne Ton")
        case .none: String(localized: "Nie")
        }
    }

    var requiringUserAction: WKAudiovisualMediaTypes {
        switch self {
        case .all: []
        case .muted: .audio
        case .none: .all
        }
    }
}

enum MediaPreferences {
    static let autoPictureInPictureKey = "Media.autoPictureInPicture"

    /// Switching away from a playing video moves it into a floating window. On by default.
    static var autoPictureInPicture: Bool {
        UserDefaults.standard.object(forKey: autoPictureInPictureKey) as? Bool ?? true
    }
}

/// The system's picture in picture for a page's video. Adapted from Search by Office Commun
/// (NativePiP.swift, MIT licence, github.com/driceroland/Search).
enum PictureInPicture {
    /// Answers "in", "out", "none" (no video) or "refused".
    static func script(enter: Bool) -> String {
        """
        (function () {
          var enter = \(enter ? "true" : "false");
          var videos = document.querySelectorAll('video');
          for (var i = 0; i < videos.length; i++) {
            var v = videos[i];
            if (v.webkitPresentationMode === 'picture-in-picture') {
              if (enter) return 'in';
              try { v.webkitSetPresentationMode('inline'); return 'out'; } catch (e) { return 'refused'; }
            }
          }
          if (!enter) return 'none';
          // The largest video playing, else (WebKit pauses pages out of sight) the largest one
          // with a picture.
          var best = null, area = -1;
          for (var pass = 0; pass < 2 && !best; pass++) {
            for (var j = 0; j < videos.length; j++) {
              var w = videos[j];
              if (w.readyState < 2 || w.ended) continue;
              if (pass === 0 && w.paused) continue;
              var box = w.getBoundingClientRect();
              if (box.width * box.height > area) { area = box.width * box.height; best = w; }
            }
          }
          if (!best) return 'none';
          best.disablePictureInPicture = false;
          if (!best.webkitSupportsPresentationMode || !best.webkitSupportsPresentationMode('picture-in-picture')) return 'refused';
          try { best.webkitSetPresentationMode('picture-in-picture'); return 'in'; } catch (e) { return 'refused'; }
        })();
        """
    }

    /// WebKit's window occlusion detection, off while a page's video floats.
    @MainActor static func setOcclusionDetection(_ webView: WKWebView, enabled: Bool) {
        let set = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        guard webView.responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(webView.method(for: set), to: Setter.self)(webView, set, enabled)
    }
}

// MARK: - Tracking parameters

/// Strips click-tracking parameters that ad networks and newsletters append to links.
/// Only names that carry nothing but tracking; anything a page might need stays.
enum TrackingParameters {
    private static let names: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid",
        "ttclid", "igshid", "igsh", "li_fat_id", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "mkt_tok",
        "oly_anon_id", "oly_enc_id", "vero_id", "wickedid", "rb_clickid", "s_cid", "_openstat",
        "epik", "srsltid",
    ]
    private static let prefixes = ["utm_", "pk_", "hsa_", "mtm_"]
    /// Share-link trackers that are only harmless to drop on these sites.
    private static let perSite: [String: Set<String>] = [
        "youtube.com": ["si", "pp", "feature"],
        "youtu.be": ["si", "feature"],
        "open.spotify.com": ["si"],
        "twitter.com": ["s", "t", "ref_src"],
        "x.com": ["s", "t", "ref_src"],
        "instagram.com": ["igshid", "igsh"],
    ]

    /// The address without tracking parameters, or `nil` when there is nothing to remove.
    static func cleaned(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.percentEncodedQueryItems, !items.isEmpty else { return nil }
        var host = url.host?.lowercased() ?? ""
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if host.hasPrefix("m.") { host.removeFirst(2) }
        let siteNames = perSite[host] ?? []
        let kept = items.filter { item in
            let name = item.name.lowercased()
            return !(names.contains(name) || siteNames.contains(name) || prefixes.contains { name.hasPrefix($0) })
        }
        guard kept.count != items.count else { return nil }
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return components.url
    }
}

// MARK: - Global Privacy Control

enum GlobalPrivacyControl {
    /// `navigator.globalPrivacyControl` for scripts. WebKit offers no way to add the matching
    /// `Sec-GPC` header to every request, so the header only goes with addresses Margin loads
    /// itself (typed, opened, cleaned or upgraded).
    static let script = WKUserScript(
        source: """
        (() => {
          try {
            Object.defineProperty(Navigator.prototype, "globalPrivacyControl",
                                  { get: () => true, configurable: true, enumerable: true });
          } catch (e) {}
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: .page
    )

    static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        if PrivacyPreferences.sendsGlobalPrivacyControl { request.setValue("1", forHTTPHeaderField: "Sec-GPC") }
        return request
    }
}

// MARK: - Site zoom

/// Remembered zoom level per site. Private tabs keep theirs only while open.
enum SiteZoom {
    private static let key = "SiteZoom.levels"
    static let steps: [Double] = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    static func level(for host: String?) -> Double {
        guard let host = normalized(host) else { return 1 }
        return stored[host] ?? 1
    }

    static func set(_ level: Double, for host: String?) {
        guard let host = normalized(host) else { return }
        var levels = stored
        levels[host] = abs(level - 1) < 0.001 ? nil : level
        UserDefaults.standard.set(levels, forKey: key)
    }

    static var count: Int { stored.count }
    static func removeAll() { UserDefaults.standard.removeObject(forKey: key) }

    static func next(from level: Double, by direction: Int) -> Double {
        if direction > 0 { return steps.first { $0 > level + 0.001 } ?? steps.last! }
        return steps.last { $0 < level - 0.001 } ?? steps.first!
    }

    static func normalized(_ host: String?) -> String? {
        guard var host = host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    private static var stored: [String: Double] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
    }
}

// MARK: - Hidden elements

/// Elements the user clicked away ("Element ausblenden"), as CSS selectors per site. They stay
/// hidden on every visit, before the page draws. Private tabs keep theirs only while open.
enum HiddenElements {
    private static let key = "HiddenElements.rules"
    static let didChange = Notification.Name("HiddenElements.didChange")
    static let messageName = "marginHide"
    static let marker = "__marginUserHidden"

    static func selectors(for host: String?) -> [String] {
        guard let host = SiteZoom.normalized(host) else { return [] }
        return stored[host] ?? []
    }

    static func add(_ selector: String, for host: String?) {
        guard let host = SiteZoom.normalized(host) else { return }
        var rules = stored
        var list = rules[host] ?? []
        guard !list.contains(selector) else { return }
        list.append(selector)
        rules[host] = list
        save(rules)
    }

    static func removeAll(for host: String?) {
        guard let host = SiteZoom.normalized(host) else { return }
        var rules = stored
        rules[host] = nil
        save(rules)
    }

    static var siteCount: Int { stored.count }

    static func removeEverything() {
        save([:])
    }

    private static var stored: [String: [String]] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
    }

    private static func save(_ rules: [String: [String]]) {
        UserDefaults.standard.set(rules, forKey: key)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// All sites' rules, for the script of a new page.
    static var allRules: [String: [String]] { stored }

    /// Style sheet script: picks the current site's selectors from `rules` and hides them.
    /// Each selector is its own rule, so one that no longer parses does not take the others down.
    /// Runs in Margin's script world: the page sees the style element, never the other sites.
    static func styleSource(rules: [String: [String]]) -> String {
        let css = rules.mapValues { $0.map { "\($0){display:none!important}" }.joined(separator: "\n") }
        let literal = (try? JSONEncoder().encode(css)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return """
        (() => {
          const rules = \(literal);
          const apply = () => {
            const host = location.hostname.toLowerCase().replace(/^www\\./, "");
            const css = rules[host] || "";
            let style = document.getElementById("\(marker)");
            if (!css) { if (style) style.remove(); return; }
            if (!style) {
              style = document.createElement("style");
              style.id = "\(marker)";
              (document.head || document.documentElement).appendChild(style);
            }
            if (style.textContent !== css) style.textContent = css;
          };
          apply();
          document.addEventListener("DOMContentLoaded", apply);
        })();
        """
    }

    /// Picker: outlines the element under the pointer and hides it on click. Stays on for more
    /// clicks until Esc or "Fertig". Reports `{selector}` per pick and `{done: true}` at the end.
    static let pickerSource = """
    (() => {
      if (window.__marginPicker) return;
      const post = (m) => { try { window.webkit.messageHandlers.\(messageName).postMessage(m); } catch (e) {} };
      const box = document.createElement("div");
      box.style.cssText = "position:fixed;z-index:2147483647;pointer-events:none;display:none;" +
        "border:2px solid #FFB020;background:rgba(255,176,32,.16);border-radius:6px;" +
        "box-sizing:border-box;transition:all 60ms ease-out";
      document.documentElement.appendChild(box);
      const previousCursor = document.documentElement.style.cursor;
      document.documentElement.style.cursor = "crosshair";
      let current = null;

      const pickable = (el) => el && el !== box && el !== document.documentElement && el !== document.body;
      const outline = (el) => {
        current = pickable(el) ? el : null;
        if (!current) { box.style.display = "none"; return; }
        const r = current.getBoundingClientRect();
        Object.assign(box.style, { display: "block", left: r.left + "px", top: r.top + "px",
                                   width: r.width + "px", height: r.height + "px" });
      };
      const unstable = /\\d{3,}|^(is-|has-)|active|hover|focus|selected|open|visible/;
      const part = (node, withIndex) => {
        let text = node.localName;
        if (node.id && !/\\d{3,}/.test(node.id)) return text + "#" + CSS.escape(node.id);
        const classes = [...node.classList].filter((c) => !unstable.test(c)).slice(0, 2);
        text += classes.map((c) => "." + CSS.escape(c)).join("");
        const parent = node.parentElement;
        if (withIndex && parent) {
          const same = [...parent.children].filter((c) => c.localName === node.localName);
          if (same.length > 1) text += ":nth-of-type(" + (same.indexOf(node) + 1) + ")";
        }
        return text;
      };
      // The shortest chain of parents that matches exactly this element; positions only
      // when names alone are not unique.
      const selector = (el) => {
        for (const withIndex of [false, true]) {
          const chain = [];
          for (let node = el; node && node.nodeType === 1 && node !== document.documentElement; node = node.parentElement) {
            chain.unshift(part(node, withIndex));
            const candidate = chain.join(" > ");
            try {
              const found = document.querySelectorAll(candidate);
              if (found.length === 1 && found[0] === el) return candidate;
            } catch (e) {}
            if (node.id && !/\\d{3,}/.test(node.id)) break;
          }
        }
        return null;
      };

      const swallow = (e) => { e.preventDefault(); e.stopImmediatePropagation(); };
      const onMove = (e) => outline(document.elementFromPoint(e.clientX, e.clientY));
      const onClick = (e) => {
        swallow(e);
        // A click without a hover before it (trackpad tap) still picks what is under it.
        if (!current) outline(document.elementFromPoint(e.clientX, e.clientY));
        if (!current) return;
        const sel = selector(current);
        current.style.setProperty("display", "none", "important");
        box.style.display = "none";
        if (sel) post({ selector: sel });
        current = null;
      };
      const onKey = (e) => { if (e.key === "Escape") { swallow(e); stop(); } };
      const onScroll = () => { box.style.display = "none"; };
      const blocked = ["mousedown", "mouseup", "pointerdown", "pointerup", "dblclick", "contextmenu"];

      const stop = () => {
        window.removeEventListener("mousemove", onMove, true);
        window.removeEventListener("click", onClick, true);
        window.removeEventListener("keydown", onKey, true);
        window.removeEventListener("scroll", onScroll, true);
        blocked.forEach((t) => window.removeEventListener(t, swallow, true));
        box.remove();
        document.documentElement.style.cursor = previousCursor;
        window.__marginPicker = null;
        post({ done: true });
      };
      window.addEventListener("mousemove", onMove, true);
      window.addEventListener("click", onClick, true);
      window.addEventListener("keydown", onKey, true);
      window.addEventListener("scroll", onScroll, true);
      blocked.forEach((t) => window.addEventListener(t, swallow, true));
      window.__marginPicker = { stop };
    })();
    """

    static let stopPickerSource = "window.__marginPicker && window.__marginPicker.stop()"
}

// MARK: - Media

/// Reports what plays in each frame and offers play/pause and picture in picture to Margin.
/// Runs in Margin's own script world, so pages cannot see or call it.
enum MediaScript {
    static let messageName = "marginMedia"

    static let script = WKUserScript(
        source: """
        (() => {
          if (window.__marginMedia) return;
          const id = Math.random().toString(36).slice(2);
          const post = (m) => { try { window.webkit.messageHandlers.\(messageName).postMessage(m); } catch (e) {} };
          const media = () => [...document.querySelectorAll("video, audio")];
          const isPlaying = (m) => !m.paused && !m.ended && m.readyState > 2;
          const report = () => {
            const all = media();
            post({
              frame: id,
              playing: all.some(isPlaying),
              video: all.some((m) => m.localName === "video" && m.videoWidth > 0),
              pip: !!document.pictureInPictureElement ||
                   all.some((m) => m.webkitPresentationMode === "picture-in-picture"),
            });
          };
          // The video worth acting on: the one playing, else the largest one with a picture.
          const target = () => {
            const videos = media().filter((m) => m.localName === "video" && m.videoWidth > 0);
            return videos.find(isPlaying) ||
                   videos.sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0] ||
                   media().find(isPlaying) || media()[0] || null;
          };
          for (const type of ["play", "playing", "pause", "ended", "emptied", "loadeddata",
                              "enterpictureinpicture", "leavepictureinpicture", "webkitpresentationmodechanged"]) {
            document.addEventListener(type, () => setTimeout(report, 0), true);
          }
          window.__marginMedia = {
            toggle() {
              const m = target();
              if (!m) return false;
              if (isPlaying(m)) m.pause(); else m.play().catch(() => {});
              return true;
            },
            pause() { media().forEach((m) => m.pause()); return true; },
          };
        })();
        """,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: false,
        in: .defaultClient
    )
}
