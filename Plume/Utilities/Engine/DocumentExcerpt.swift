import WebKit

/// A bounded sample of the main-frame text on screen, prepared locally for review.
///
/// It takes only the lines that the person can see. It leaves out words behind other parts of the page, words that
/// are too faint, small or clipped to read, and everything on a page with a password, card or file field. A page can
/// still show misleading text.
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
        /// A literal search of the whole document that moves nothing.
        case locate
        /// A literal search that reveals the first matching text node.
        case reveal
    }

    private static let program = """
        const root = document.body;
        if (!root || document.designMode === 'on' || root.isContentEditable) return null;
        const sensitive = 'input[type=password i],input[type=file i],[autocomplete*="cc-" i],' +
          '[autocomplete~="one-time-code" i],input[autocomplete*="password" i],object,embed';
        // WebKit draws these with a shadow tree of its own. A page can't add one to them.
        const native = 'input,textarea,select,button,video,audio';
        let elements = 50000;
        for (const scopes = [document]; scopes.length;) {
          const scope = scopes.pop();
          if (scope.querySelector(sensitive)) return null;
          const all = document.createTreeWalker(scope, NodeFilter.SHOW_ELEMENT);
          for (let e = all.nextNode(); e; e = all.nextNode()) {
            if (--elements < 0) return null;
            if (e.shadowRoot && !e.matches(native)) scopes.push(e.shadowRoot);
          }
        }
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
        const searching = kind === 'locate' || kind === 'reveal';
        const excluded = 'script,style,noscript,template,form,button,select,option,textarea,iframe,object,embed,' +
          '[hidden],[inert],[aria-hidden="true"],[contenteditable],[role="textbox"]';
        const selector = kind === 'headings' ? 'h1,h2,h3,h4,h5,h6' : 'p,li,h1,h2,h3,h4,h5,h6,blockquote,pre';

        // Reads the opacity and brightness of a computed color. Other color spaces have no known brightness.
        function paint(text) {
          const values = (text.match(/-?[\\d.]+(?:e-?\\d+)?/g) ?? []).map(Number);
          const bytes = text.startsWith('rgb');
          const light = bytes || text.startsWith('color(srgb ')
            ? values.slice(0, 3).map(v => bytes ? v / 255 : v)
                .map(v => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4)
                .reduce((sum, v, i) => sum + v * [0.2126, 0.7152, 0.0722][i], 0)
            : null;
          return { light, alpha: bytes ? values[3] ?? 1 : text.includes('/') ? values.at(-1) : 1 };
        }
        const dark = matchMedia('(prefers-color-scheme: dark)').matches &&
          getComputedStyle(document.documentElement).colorScheme.includes('dark');
        const v = visualViewport;
        const screen = searching
          ? { left: -scrollX, top: -scrollY, right: Infinity, bottom: Infinity }
          : { left: v.offsetLeft, top: v.offsetTop, right: v.offsetLeft + v.width, bottom: v.offsetTop + v.height };
        // The part of the screen where an element's words can show, or null when its style hides them.
        const areas = new Map([[null, { ...screen, opacity: 1, back: dark ? null : 1 }]]);
        function area(element) {
          if (areas.has(element)) return areas.get(element);
          let result = area(element.parentElement);
          if (result) {
            const style = getComputedStyle(element);
            const fill = paint(style.backgroundColor);
            result = { ...result, opacity: result.opacity * parseFloat(style.opacity) };
            if (style.backgroundImage !== 'none' || (fill.alpha > 0 && fill.alpha < 0.9)) result.back = null;
            else if (fill.alpha >= 0.9) result.back = fill.light;
            const page = element === root || element === document.documentElement;
            const flow = style.overflowX + ' ' + style.overflowY;
            if (result.opacity < 0.3 || style.clipPath !== 'none' || /opacity|blur/.test(style.filter)) result = null;
            else if (!page && flow !== 'visible visible' && !/^(inline|contents)$/.test(style.display) &&
              !(searching && /auto|scroll/.test(flow) && element.clientHeight > 0)) {
              const box = element.getBoundingClientRect();
              result.left = Math.max(result.left, box.left); result.right = Math.min(result.right, box.right);
              result.top = Math.max(result.top, box.top); result.bottom = Math.min(result.bottom, box.bottom);
            }
          }
          areas.set(element, result);
          return result;
        }
        function meets(box, part) {
          return box.width >= 2 && box.height >= 2 && box.right > part.left && box.left < part.right &&
            box.bottom > part.top && box.top < part.bottom;
        }
        // Whether something solid from another part of the page lies on top.
        function covered(element, box, part) {
          const x = (Math.max(box.left, part.left) + Math.min(box.right, part.right)) / 2;
          const y = (Math.max(box.top, part.top) + Math.min(box.bottom, part.bottom)) / 2;
          for (const hit of document.elementsFromPoint(x, y)) {
            if (hit.contains(element) || element.contains(hit)) return false;
            if (hit.matches('img,video,canvas,iframe') || paint(getComputedStyle(hit).backgroundColor).alpha >= 0.9)
              return true;
          }
          return false;
        }
        const range = document.createRange();
        let steps = 6000;
        // Halves a text until each piece is on the screen or off it. This follows lines in any layout.
        function shown(node, part, start, end) {
          if (--steps < 0) return '';
          range.setStart(node, start); range.setEnd(node, end);
          const box = range.getBoundingClientRect();
          if (!box.width || !box.height) return ' ';
          if (box.right <= part.left || box.left >= part.right || box.bottom <= part.top || box.top >= part.bottom)
            return '';
          if (box.left >= part.left && box.right <= part.right && box.top >= part.top && box.bottom <= part.bottom)
            return node.substringData(start, end - start);
          let middle = (start + end) >> 1;
          if (middle > start && /[\\uDC00-\\uDFFF]/.test(node.data[middle])) middle -= 1;
          if (middle > start) return shown(node, part, start, middle) + shown(node, part, middle, end);
          const x = (box.left + box.right) / 2, y = (box.top + box.bottom) / 2;
          const inside = x >= part.left && x <= part.right && y >= part.top && y <= part.bottom;
          return inside ? node.substringData(start, end - start) : '';
        }

        const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
        let parts = [], remaining = 6000, limit = 100000;
        for (let n = walker.nextNode(); n; n = walker.nextNode()) {
          if (--limit < 0) break;
          let element = kind === 'links' ? n : n.parentElement;
          if (!element || element.nodeType !== Node.ELEMENT_NODE) continue;
          if (kind === 'links') {
            if (!element.matches('a[href]:not([download])')) continue;
          } else if (n.nodeType !== Node.TEXT_NODE || !element.closest(selector) || !n.data.trim()) continue;
          // Most of a long page is off the screen. Its style never matters.
          range.selectNodeContents(n);
          const box = range.getBoundingClientRect();
          if (!meets(box, screen)) continue;
          if (element.closest(excluded) || !element.checkVisibility({opacityProperty:true,visibilityProperty:true})) continue;
          const part = area(element), style = getComputedStyle(element);
          if (!part || style.visibility !== 'visible' || parseFloat(style.fontSize) < 6) continue;
          if (!style.webkitBackgroundClip.includes('text')) {
            const ink = paint(style.webkitTextFillColor);
            const pair = [ink.light, part.back];
            if (ink.alpha < 0.3 || (!pair.includes(null) &&
              (Math.max(...pair) + 0.05) / (Math.min(...pair) + 0.05) < 1.2)) continue;
          }
          if (!meets(box, part)) continue;
          if (kind === 'links') {
            const raw = element.getAttribute('href');
            if (!raw || raw.length > 1024 || covered(element, box, part)) continue;
            let url;
            try { url = new URL(raw, document.baseURI); } catch { continue; }
            if (url.protocol !== 'https:' || url.username || url.password) continue;
            url.search = ''; url.hash = '';
            if (url.href.length <= 1024 && !parts.includes(url.href)) parts.push(url.href);
            if (parts.length >= 24) break;
          } else if (searching) {
            if (!n.data.replace(/\\s+/g, ' ').toLowerCase().includes(value.toLowerCase())) continue;
            if (covered(element, box, part)) continue;
            if (kind === 'locate') return ['Found'];
            element.scrollIntoView({block:'center', behavior:'instant'});
            return ['Revealed'];
          } else {
            if (covered(element, box, part)) continue;
            let text = shown(n, part, 0, n.length).replace(/\\s+/g, ' ').trim().slice(0, remaining);
            if (text && kind === 'outline') text = element.closest(selector).localName + ' ' + text;
            if (text) { parts.push(text); remaining -= text.length + 1; }
            if (remaining <= 0 || parts.length >= 256) break;
          }
        }
        return kind === 'locate' ? ['None'] : kind === 'reveal' ? null : parts;
        """

    /// A separate place to run for each read.
    ///
    /// From macOS 27 it can look for fields inside closed components.
    private static func world() -> WKContentWorld {
        guard #available(macOS 27, *) else { return .world(name: "Plume.DocumentExcerpt") }
        let configuration = WKContentWorld.Configuration()
        configuration.allowAccessingClosedShadowRoots = true
        return WKContentWorld(configuration: configuration)
    }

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
                program, arguments: ["kind": kind.rawValue, "value": value], in: nil, contentWorld: world())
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
