// Only Plume's native browser process calls this check in this isolated world.
// Never read control values or expose an answer to the document.
(() => {
    "use strict";
    let edited = false;
    const mark = event => {
        if (event.isTrusted && !(event.target instanceof HTMLMediaElement) &&
            !(event.target instanceof HTMLInputElement && event.target.type === "range")) edited = true;
    };
    window.addEventListener("input", mark, true);
    window.addEventListener("change", mark, true);

    const sensitive = 'input[type=password i],input[type=email i],:autofill,fencedframe,' +
        '[autocomplete*="cc-" i],[autocomplete~="one-time-code" i],' +
        '[autocomplete*="password" i],[autocomplete~="username" i],[autocomplete~="webauthn" i]';
    const hosts = "article,aside,blockquote,body,div,footer,h1,h2,h3,h4,h5,h6,header,main,nav,p,section,span";
    function canPreview() {
        if (edited || document.readyState !== "complete" || document.designMode === "on" ||
            document.contentType !== "text/html" || !chrome.dom?.openOrClosedShadowRoot) return false;
        let remaining = 12000;
        function inspect(root, depth) {
            if (depth > 12) return false;
            const nodes = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT);
            for (let node = nodes.nextNode(); node; node = nodes.nextNode()) {
                if (--remaining < 0 || node.matches(sensitive)) return false;
                if (node.matches('object,embed') && node.getClientRects().length) return false;
                if (node.matches('iframe,frame')) {
                    if (getComputedStyle(node).visibility === "hidden") continue;
                    const box = node.getBoundingClientRect();
                    if (node.offsetWidth || node.offsetHeight || box.width || box.height) return false;
                }
                if (node.matches('[contenteditable]:not([contenteditable=false i]),[role=textbox i]') &&
                    !node.matches('div[contenteditable=true i]:empty,div[contenteditable=""]:empty') &&
                    !(node.isContentEditable && node.childNodes.length === 1 && node.firstChild.nodeName === "BR") &&
                    !(node.matches("input,textarea") && !node.hasAttribute("contenteditable"))) return false;
                if (node.matches("input,textarea")) {
                    if (node.type === "file" && !node.getClientRects().length) continue;
                    if (["hidden","submit","reset","button","checkbox","radio","range"].includes(node.type)) continue;
                    if (!["text","search","textarea"].includes(node.type) ||
                        !node.matches(':not([autocomplete]),[autocomplete=""],[autocomplete=off i],[autocomplete=on i]') ||
                        !(node.type === "search" || node.matches(":placeholder-shown") ||
                          !node.getClientRects().length || node.matches('[role=searchbox i],[name=search i],[name=search_query i],[name=q i]') ||
                          node.closest('search,form[role=search i]'))) return false;
                }
                // Inspect author hosts only. Internal browser controls have user-agent shadow trees.
                if (node instanceof HTMLElement && (node.localName.includes("-") || node.matches(hosts))) {
                    const shadow = chrome.dom.openOrClosedShadowRoot(node);
                    if (shadow && !inspect(shadow, depth + 1)) return false;
                }
            }
            return true;
        }
        return inspect(document, 0) && !edited;
    }
    Object.defineProperty(globalThis, Symbol.for("Plume.canPreview"), {value: canPreview});
})();
