// Plume's fixed question for a page that two fingers pull down.
//
// The renderer helper runs it once in a gesture that starts downward, to learn whether everything under the pointer
// stands at its top and whether the page uses the wheel itself. `PagePull` holds the same function for WebKit.
// A page can change or fake all of this. It only gains that a person can or can't load it again this way.

#ifndef PLUME_PULL_SCRIPT_H_
#define PLUME_PULL_SCRIPT_H_

#ifdef __cplusplus

namespace plume {

inline constexpr char kPullScript[] = R"JS(
(x, y, send) => {
    const atTop = () => {
        const left = x * innerWidth, down = y * innerHeight;
        let item = document.elementFromPoint(left, down);
        for (let depth = 0; depth < 16 && item?.shadowRoot; ++depth) {
            const inner = item.shadowRoot.elementFromPoint(left, down);
            if (!inner || inner === item) break;
            item = inner;
        }
        if (!item || /^(iframe|frame|object|embed)$/i.test(item.tagName)) return false;
        for (let node = item; node; node = node.assignedSlot ?? node.parentElement ?? node.getRootNode().host) {
            const hidden = node.scrollHeight - node.clientHeight;
            if (hidden < 2) continue;
            const style = getComputedStyle(node), root = node === document.scrollingElement;
            if (!root && !/auto|scroll/.test(style.overflowY)) continue;
            // A chat that starts at its end counts backward from there.
            const first = !root && style.flexDirection === 'column-reverse' ? -hidden : 0;
            if (node.scrollTop > first + 1) return false;
        }
        return true;
    };
    if (!atTop()) return void send(false);
    const heard = event => {
        clearTimeout(timer);
        // The page is done with the event by then.
        setTimeout(() => send(!event.defaultPrevented && atTop()));
    };
    // Without a listener of its own the page may never get the event.
    const timer = setTimeout(() => {
        removeEventListener('wheel', heard, true);
        send(atTop());
    }, 80);
    addEventListener('wheel', heard, {capture: true, once: true, passive: true});
}
)JS";

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_PULL_SCRIPT_H_
