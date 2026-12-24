// CEF resolves getUserMedia through Plume, independently of Chromium's saved site settings.
// Reflect an approved microphone or camera only in the requesting document. No native bridge or storage.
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

    // Plume remembers an answer until quit or reset, so it outlives the track that asked. Meeting sites stop
    // a first test stream, and would otherwise read "prompt" and ask again on every click.
    const microphone = {allowed: false, statuses: new Set()};
    const camera = {allowed: false, statuses: new Set()};

    function update(device, next) {
        if (next === device.allowed) return;
        device.allowed = next;
        for (const ref of [...device.statuses]) {
            const status = ref.deref();
            if (!status) device.statuses.delete(ref);
            else if (state.call(status) === "prompt") status.dispatchEvent(new Event("change"));
        }
    }

    // Moving the camera is a separate permission that Plume never grants.
    function device(status, descriptor) {
        if (status.name === "audio_capture" || status.name === "microphone") return microphone;
        if ((status.name === "video_capture" || status.name === "camera") && !descriptor?.panTiltZoom) return camera;
        return null;
    }

    // Keep the original promise and rejection. Observe the answer without holding a stream open.
    devices.getUserMedia = function getUserMedia(...args) {
        const result = Reflect.apply(capture, this, args);
        if (this === devices) result.then(stream => {
            if (stream.getAudioTracks().length > 0) update(microphone, true);
            if (stream.getVideoTracks().length > 0) update(camera, true);
        }, error => {
            // The refusal of a combined request doesn't say which of the two devices was refused.
            if (error?.name !== "NotAllowedError") return;
            const audio = Boolean(args[0]?.audio), video = Boolean(args[0]?.video);
            if (audio !== video) update(audio ? microphone : camera, false);
        });
        return result;
    };

    permissions.query = function queryPermission(descriptor) {
        const result = Reflect.apply(query, this, arguments);
        if (this === permissions) result.then(status => {
            const asked = device(status, descriptor);
            if (!asked) return;
            for (const ref of asked.statuses) if (!ref.deref()) asked.statuses.delete(ref);
            if (asked.statuses.size < 64) asked.statuses.add(new WeakRef(status));
            if (!Object.isExtensible(status)) return;
            Object.defineProperty(status, "state", {
                configurable: true,
                get() {
                    const native = state.call(this);
                    return this === status && native === "prompt" && asked.allowed ? "granted" : native;
                }
            });
        }, () => {});
        return result;
    };

    addEventListener("pagehide", () => {
        for (const item of [microphone, camera]) {
            update(item, false);
            item.statuses.clear();
        }
    });
})();
