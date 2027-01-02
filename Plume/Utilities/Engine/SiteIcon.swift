import CoreGraphics

/// A space's short-lived collection of decoded HTTPS icons, never written to disk.
final class SiteIcon {
    /// A single reusable picture for an exact HTTPS authority and icon path.
    struct Entry {
        /// The escaped path to compare inside the isolated world.
        let path: String
        /// The small raster shared by matching tabs.
        let image: CGImage
        /// The latest time another tab may reuse this image.
        let expires: ContinuousClock.Instant

        /// Cost of this decoded plane, including row padding.
        var bytes: Int { image.bytesPerRow * image.height }
    }

    private var used = 0
    private var entries: [String: Entry] = [:]

    /// Looks up a fresh image without starting a request.
    ///
    /// - Parameters:
    ///   - site: The exact committed HTTPS authority.
    ///   - now: The current monotonic time.
    /// - Returns: The most recent image or nil after expiry.
    func entry(for site: String, now: ContinuousClock.Instant = .now) -> Entry? {
        guard let item = entries[site] else { return nil }
        guard item.expires > now else {
            entries[site] = nil
            used -= item.bytes
            return nil
        }
        return item
    }

    /// Retains at most 64 small rasters for at most fifteen minutes.
    ///
    /// - Parameters:
    ///   - image: The validated thumbnail.
    ///   - site: The committed HTTPS authority, including any explicit port.
    ///   - path: The escaped same-origin image path.
    ///   - seconds: Remaining freshness allowed by the response.
    ///   - now: The start of the request, so time spent loading counts against freshness.
    func insert(_ image: CGImage, for site: String, path: String, seconds: Int, now: ContinuousClock.Instant) {
        guard seconds > 0, path.hasPrefix("/"), path.utf8.count <= 2048,
            IsolatedImage.fitsIcon(image)
        else { return }
        // Keep the original 64 × 54 × 54 RGBA byte budget even for larger icons.
        let budget = 64 * 54 * 54 * 4
        guard image.bytesPerRow <= budget / image.height else { return }
        let entry = Entry(path: path, image: image, expires: now + .seconds(min(seconds, 900)))
        used -= entries.removeValue(forKey: site)?.bytes ?? 0
        while entries.count >= 64 || used + entry.bytes > budget,
            let oldest = entries.min(by: { $0.value.expires < $1.value.expires })
        {
            used -= oldest.value.bytes
            entries[oldest.key] = nil
        }
        entries[site] = entry
        used += entry.bytes
    }

    /// Prefers inline PNG, then an exact-origin icon, touch icon or root favicon without a retry.
    ///
    /// The caller explicitly enables remote reads for ordinary secure pages only. The response
    /// stays in the web process until the byte budget is known. Never return a URL to a loader.
    /// A document whose HTML never arrived in full gets no remote read.
    static let script = """
        const origin = new URL(expected).origin;
        if (location.origin !== origin || !document.head) return null;
        const nodes = document.head.children;
        const prefix = 'data:image/png;base64,';
        let candidate = null;
        let quality = -1;
        for (let i = 0; i < Math.min(nodes.length, 64); ++i) {
            const node = nodes[i];
            if (node.localName !== 'link') continue;
            const icon = node.relList?.contains('icon');
            if (!icon && !node.relList?.contains('apple-touch-icon') &&
                !node.relList?.contains('apple-touch-icon-precomposed')) continue;
            const value = node.getAttribute('href');
            if (!value) continue;
            if (value.length <= prefix.length + 65536 && value.startsWith(prefix))
                return { data: value.slice(prefix.length) };
            if (!remote || value.length > 1024) continue;
            try {
                const url = new URL(value, document.baseURI);
                if (url.origin !== location.origin || url.protocol !== 'https:' || url.username ||
                    url.password || url.search || url.hash || url.href.length > 2048) continue;
                const path = url.pathname.toLowerCase();
                if (!path.endsWith('.png') && !(icon && path.endsWith('.ico'))) continue;
                // Treat dimensions only as a hint. The service verifies every frame independently.
                const sizes = node.getAttribute('sizes') || '';
                const square = sizes.length <= 16 && /^([1-9][0-9]{0,2})x([1-9][0-9]{0,2})$/i.exec(sizes);
                const side = square && square[1] === square[2] ? Number(square[1]) : 0;
                const rank = side && side <= 512 ? Math.min(side, \(IsolatedImage.iconSide)) : icon ? 1 : 0;
                if (rank > quality) {
                    quality = rank;
                    candidate = url.href;
                }
            } catch { continue; }
        }
        if (!remote || location.protocol !== 'https:' || !isSecureContext) return null;
        // The missing part of a cut-off page could hold a password field. WebKit may call its readyState complete.
        if (!(performance.getEntriesByType('navigation')[0]?.domContentLoadedEventEnd > 0)) return null;
        const sensitive = 'input[type="password" i],[autocomplete*="password" i],[autocomplete*="cc-" i],' +
            '[autocomplete~="one-time-code" i],[autocomplete~="username" i],[autocomplete~="webauthn" i]';
        if (document.querySelector(sensitive)) return null;
        const target = candidate || new URL('/favicon.ico', origin).href;
        const path = new URL(target).pathname;
        if (path === cached) return { hit: true };
        const abort = new AbortController();
        const stop = () => abort.abort();
        const timer = setTimeout(stop, 2500);
        window.addEventListener('pagehide', stop, { once: true });
        try {
            const response = await fetch(target, {
                credentials: 'omit', mode: 'same-origin', referrerPolicy: 'no-referrer',
                redirect: 'error', cache: 'no-store', signal: abort.signal
            });
            const limit = 49152;
            if (response.status !== 200 || !response.body || response.redirected ||
                response.url !== target || Number(response.headers.get('content-length')) > limit) return null;
            const mime = response.headers.get('content-type')?.split(';')[0].trim().toLowerCase();
            if (!['image/png', 'image/x-icon', 'image/ico', 'image/vnd.microsoft.icon'].includes(mime)) return null;
            const reader = response.body.getReader();
            let bytes = '';
            for (;;) {
                const chunk = await reader.read();
                if (chunk.done) break;
                if (chunk.value.length > limit - bytes.length) return null;
                bytes += String.fromCharCode(...chunk.value);
            }
            if (!bytes.length || location.origin !== origin || document.querySelector(sensitive)) return null;
            const policy = (response.headers.get('cache-control') || '').toLowerCase().split(',').map(s => s.trim());
            const ages = policy.filter(s => s.startsWith('max-age='));
            const age = Number(response.headers.get('age') || 0);
            // Only decoded pixels are shared. Content coding never survives the decode.
            const vary = (response.headers.get('vary') || '').toLowerCase().trim();
            let seconds = 0;
            if (ages.length === 1 && /^max-age=[0-9]+$/.test(ages[0]) && Number.isSafeInteger(age) && age >= 0 &&
                !policy.some(s => s.startsWith('no-store') || s.startsWith('no-cache')) &&
                (!vary || vary === 'accept-encoding')) {
                seconds = Math.max(0, Math.min(900, Number(ages[0].slice(8)) - age));
            }
            return { data: btoa(bytes), path, seconds };
        } catch { return null; }
        finally {
            clearTimeout(timer);
            window.removeEventListener('pagehide', stop);
            stop();
        }
        """
}
