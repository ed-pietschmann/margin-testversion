import Foundation

/// Builds the user script behind the per-page blocked counter.
///
/// The script runs in an isolated content world, so pages can neither see nor tamper with it.
/// It does two cheap things and leaves rule matching to `BlockedRequestMatcher` in Swift:
/// - reports every new resource URL in the DOM (scripts, images, frames, …) in batches
/// - counts elements hidden by generic `css-display-none` rules, in small time slices so a
///   long selector list never blocks the page
///
/// fetch/XHR/beacon requests are not visible from the DOM and are not counted.
nonisolated enum BlockedCounterScript {
    private nonisolated struct Config: Encodable {
        let handler: String
        let selectors: [String]
    }

    static func source(for rules: [ContentBlockerRule], messageHandler: String) -> String {
        let selectors = rules.compactMap { rule -> String? in
            guard rule.action.type == .cssDisplayNone, rule.trigger.ifDomain == nil else { return nil }
            return rule.action.selector
        }
        let config = Config(handler: messageHandler, selectors: selectors)
        let json = (try? JSONEncoder().encode(config)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
        return template.replacingOccurrences(of: "__MARGIN_CONFIG__", with: json)
    }

    private static let template = #"""
    (() => {
      "use strict";
      const config = __MARGIN_CONFIG__;
      if (!config) return;
      const handler = window.webkit?.messageHandlers?.[config.handler];
      if (!handler) return;

      const ATTRS = ["src", "href", "data"];
      const SELECTOR = "script[src], img[src], iframe[src], frame[src], embed[src], object[data], " +
        "source[src], video[src], audio[src], link[href]";

      const seen = new Set();
      let pending = [];
      let hidden = 0;
      let lastHidden = -1;

      const report = (raw) => {
        if (!raw) return;
        let url;
        try { url = new URL(raw, location.href).href; } catch (e) { return; }
        if (!/^https?:/i.test(url) || seen.has(url)) return;
        seen.add(url);
        pending.push(url);
      };
      const scanElement = (el) => {
        if (!el.getAttribute) return;
        for (const a of ATTRS) report(el.getAttribute(a));
      };
      const scanTree = (root) => {
        if (root.matches && root.matches(SELECTOR)) scanElement(root);
        if (root.querySelectorAll) root.querySelectorAll(SELECTOR).forEach(scanElement);
      };

      // Hidden elements: walk the selector chunks within a small time budget per slice.
      const idle = window.requestIdleCallback
        ? (cb) => window.requestIdleCallback(cb, { timeout: 2000 })
        : (cb) => setTimeout(() => cb({ timeRemaining: () => 6 }), 60);
      let countRunning = false;
      let countAgain = false;
      const countHidden = () => {
        if (countRunning) { countAgain = true; return; }
        countRunning = true;
        const found = new Set();
        let index = 0;
        const step = (deadline) => {
          while (index < config.selectors.length && deadline.timeRemaining() > 1) {
            try { document.querySelectorAll(config.selectors[index]).forEach((el) => found.add(el)); } catch (e) {}
            index++;
          }
          if (index < config.selectors.length) { idle(step); return; }
          hidden = found.size;
          countRunning = false;
          schedule();
          if (countAgain) { countAgain = false; setTimeout(countHidden, 3000); }
        };
        idle(step);
      };

      let timer = null;
      const send = () => {
        timer = null;
        if (pending.length === 0 && hidden === lastHidden) return;
        lastHidden = hidden;
        handler.postMessage({ href: location.href, urls: pending, hidden });
        pending = [];
      };
      function schedule() { if (!timer) timer = setTimeout(send, 400); }

      scanTree(document);
      schedule();
      countHidden();

      let mutationCount = 0;
      new MutationObserver((mutations) => {
        for (const m of mutations) {
          if (m.type === "attributes") scanElement(m.target);
          else m.addedNodes.forEach((n) => { if (n.nodeType === 1) scanTree(n); });
        }
        if (pending.length) schedule();
        // Recount hidden elements now and then while the page keeps changing.
        if (++mutationCount % 50 === 0) countHidden();
      }).observe(document.documentElement, {
        childList: true, subtree: true, attributes: true, attributeFilter: ATTRS
      });
      window.addEventListener("load", () => setTimeout(countHidden, 1500), { once: true });
    })();
    """#
}
