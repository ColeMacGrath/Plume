import WebKit

/// Searches a bounded portion of the main document without exporting text or changing selection.
enum DocumentSearch {
    private static let program = """
        const root = document.body;
        if (!root || document.designMode === 'on' || root.isContentEditable) return false;
        const needle = phrase.toLowerCase().replace(/\\s+/g, ' ');
        if (!needle.length) return false;
        const excluded = 'script,style,noscript,template,form,input,textarea,select,option,iframe,object,embed,' +
            '[hidden],[inert],[aria-hidden="true"],[contenteditable],[role="textbox"]';
        let node = root, remaining = 262144, nodes = 8192, parts = [];
        while (node && remaining > 0 && nodes-- > 0) {
            const skip = node.nodeType === Node.ELEMENT_NODE && node.matches(excluded);
            if (!skip && node.nodeType === Node.TEXT_NODE) {
                const slice = node.substringData(0, remaining);
                parts.push(slice);
                remaining -= slice.length;
            }
            if (!skip && node.firstChild) { node = node.firstChild; continue; }
            while (node !== root && !node.nextSibling) node = node.parentNode;
            if (node === root) break;
            node = node.nextSibling;
        }
        return parts.join(' ').toLowerCase().replace(/\\s+/g, ' ').includes(needle);
        """

    /// Looks for a literal without turning the phrase into script or a regular expression.
    ///
    /// - Parameters:
    ///   - phrase: A local query, bounded before dispatch.
    ///   - view: A live, already loaded page in the requesting window.
    /// - Returns: Whether the isolated document found a match. Errors and cancellation return false.
    static func contains(_ phrase: String, in view: WKWebView) async -> Bool {
        guard !Task.isCancelled, !view.isLoading, !phrase.isEmpty, phrase.utf8.count <= 512 else { return false }
        do {
            let result = try await view.callAsyncJavaScript(
                program, arguments: ["phrase": phrase], in: nil,
                contentWorld: .world(name: "Plume.DocumentSearch"))
            return !Task.isCancelled && result as? Bool == true
        } catch { return false }
    }
}
