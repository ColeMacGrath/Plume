// CEF resolves getUserMedia through Plume, independently of Chromium's saved site settings.
// Reflect a real live microphone only in the requesting document. No native bridge or storage.
(() => {
    "use strict";
    if (self !== top || !isSecureContext || location.protocol !== "https:") return;
    const devices = navigator.mediaDevices;
    const permissions = navigator.permissions;
    const capture = devices?.getUserMedia;
    const query = permissions?.query;
    if (!capture || !query || !globalThis.PermissionStatus) return;
    const state = Object.getOwnPropertyDescriptor(PermissionStatus.prototype, "state")?.get;
    if (!state) return;

    const tracks = new Set();
    const statuses = new Set();
    let live = false;

    function hasInput() {
        for (const ref of tracks) {
            if (ref.deref()?.readyState === "live") return true;
            tracks.delete(ref);
        }
        return false;
    }

    function update() {
        const next = hasInput();
        if (next === live) return;
        live = next;
        for (const ref of [...statuses]) {
            const status = ref.deref();
            if (!status) statuses.delete(ref);
            else if (state.call(status) === "prompt") status.dispatchEvent(new Event("change"));
        }
    }

    // Keep the original promise and rejection. Observe successful capture without holding a stream open.
    devices.getUserMedia = function getUserMedia(...args) {
        const result = Reflect.apply(capture, this, args);
        if (this === devices) result.then(stream => {
            update();
            for (const track of stream.getAudioTracks()) {
                if (track.readyState !== "live" || tracks.size >= 32) continue;
                tracks.add(new WeakRef(track));
                track.addEventListener("ended", update, {once: true});
                stream.addEventListener("inactive", update, {once: true});
            }
            update();
        }, () => {});
        return result;
    };

    permissions.query = function queryPermission(descriptor) {
        const result = Reflect.apply(query, this, arguments);
        if (this === permissions) result.then(status => {
            if (status.name !== "audio_capture" && status.name !== "microphone") return;
            for (const ref of statuses) if (!ref.deref()) statuses.delete(ref);
            if (statuses.size < 64) statuses.add(new WeakRef(status));
            if (!Object.isExtensible(status)) return;
            Object.defineProperty(status, "state", {
                configurable: true,
                get() {
                    const native = state.call(this);
                    return this === status && native === "prompt" && hasInput() ? "granted" : native;
                }
            });
        }, () => {});
        return result;
    };

    addEventListener("pagehide", () => {
        tracks.clear();
        update();
        statuses.clear();
    });
})();
