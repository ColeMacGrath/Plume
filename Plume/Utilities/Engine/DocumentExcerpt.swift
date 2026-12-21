import WebKit

/// A bounded sample of rendered main-frame text, prepared locally for review.
enum DocumentExcerpt {
    /// Which parts of a document to include in a review.
    enum Kind: String {
        /// Text in paragraphs, list items and headings.
        case prose
        /// Heading text only.
        case headings
        /// Absolute HTTPS links, stripped of queries and fragments.
        case links
        /// Visible prose with its nearest semantic element.
        case outline
        /// A fixed viewport movement with no arbitrary selector.
        case scroll
        /// A literal search that reveals the first matching text node.
        case reveal
    }

    private static let program = """
        const root = document.body;
        if (!root || document.designMode === "on" || root.isContentEditable) return null;
        if (document.querySelector('input[type=password],[autocomplete*="cc-" i],[autocomplete~="one-time-code" i]')) return null;
        if (document.querySelector('input[autocomplete*="password" i],input[type=file],object,embed')) return null;
        if (kind === 'scroll') {
          const viewport = document.scrollingElement;
          if (!viewport) return null;
          const step = Math.max(1, Math.floor(innerHeight * 0.8));
          switch (value) {
            case 'top': viewport.scrollTop = 0; break;
            case 'bottom': viewport.scrollTop = viewport.scrollHeight; break;
            case 'up': viewport.scrollTop -= step; break;
            case 'down': viewport.scrollTop += step; break;
            default: return null;
          }
          return ['Scrolled'];
        }
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
        const excluded = 'script,style,noscript,template,form,button,select,option,textarea,iframe,object,embed,' +
          '[hidden],[inert],[aria-hidden="true"],[contenteditable],[role="textbox"]';
        const selector = kind === 'headings' ? 'h1,h2,h3,h4,h5,h6' : 'p,li,h1,h2,h3,h4,h5,h6,blockquote,pre';
        let parts = [], remaining = 6000, limit = 8192;
        for (let n = walker.nextNode(); n; n = walker.nextNode()) {
          if (--limit < 0) break;
          let element = kind === 'links' ? n : n.parentElement;
          if (!element || element.nodeType !== Node.ELEMENT_NODE) continue;
          if (kind === 'links') {
            if (!element.matches('a[href]:not([download])')) continue;
          } else if (n.nodeType !== Node.TEXT_NODE || !element.closest(selector)) continue;
          if (element.closest(excluded) || !element.checkVisibility({opacityProperty:true,visibilityProperty:true})) continue;
          const style = getComputedStyle(element);
          if (style.visibility !== 'visible' || style.opacity === '0' || style.color === 'rgba(0, 0, 0, 0)' ||
              parseFloat(style.fontSize) < 6 || style.clipPath !== 'none') continue;
          const range = document.createRange();
          range.selectNodeContents(n);
          const rect = range.getBoundingClientRect();
          if (rect.width < 2 || rect.height < 2 || rect.right <= 0 || rect.bottom <= 0 ||
              rect.left >= innerWidth || rect.top >= innerHeight) continue;
          if (kind === 'links') {
            const raw = element.getAttribute('href');
            if (!raw || raw.length > 1024) continue;
            let url;
            try { url = new URL(raw, document.baseURI); } catch { continue; }
            if (url.protocol !== 'https:' || url.username || url.password) continue;
            url.search = ''; url.hash = '';
            if (url.href.length <= 1024 && !parts.includes(url.href)) parts.push(url.href);
            if (parts.length >= 24) break;
          } else {
            let text = n.substringData(0, remaining).replace(/\\s+/g,' ').trim();
            if (text && kind === 'reveal' && text.toLowerCase().includes(value.toLowerCase())) {
              element.scrollIntoView({block:'center', behavior:'instant'});
              return ['Revealed'];
            }
            if (text && kind === 'outline') text = element.closest(selector).localName + ' ' + text;
            if (text) { parts.push(text); remaining -= text.length + 1; }
            if (remaining <= 0 || parts.length >= 256) break;
          }
        }
        return kind === 'reveal' ? null : parts;
        """

    /// Builds review text without exposing field values, raw markup or a script input.
    /// - Parameters:
    ///   - kind: A fixed subset of main-frame nodes.
    ///   - value: A direction or literal text passed as data, never executable code.
    ///   - view: The session's current page.
    /// - Returns: Plain text or nil if the page cannot provide a safe excerpt.
    static func read(_ kind: Kind, value: String = "", from view: WKWebView) async -> String? {
        guard !Task.isCancelled, !view.isLoading, let original = view.url else { return nil }
        do {
            let raw = try await view.callAsyncJavaScript(
                program, arguments: ["kind": kind.rawValue, "value": value],
                in: nil, contentWorld: .world(name: "Plume.DocumentExcerpt"))
            guard !Task.isCancelled, !view.isLoading, view.url == original, let parts = raw as? [String],
                parts.count <= 256
            else { return nil }
            var lines = [String]()
            var remaining = 6000
            for part in parts {
                guard part.utf8.count <= 24_000 else { return nil }
                let line: String
                if kind == .links {
                    guard let url = URL(string: part, encodingInvalidCharacters: false), url.scheme == "https",
                        url.query == nil, url.fragment == nil, WebAddress.assistantDestination(url) != nil
                    else { continue }
                    line = part
                } else {
                    line = String(
                        part.unicodeScalars.filter {
                            !$0.properties.isDefaultIgnorableCodePoint && !CharacterSet.controlCharacters.contains($0)
                        })
                }
                if line.isEmpty { continue }
                guard line.utf16.count <= remaining else { break }
                lines.append(line)
                remaining -= line.utf16.count + 1
            }
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        } catch { return nil }
    }
}
