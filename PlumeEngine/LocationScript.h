// Plume's fixed function for a website's location calls.
//
// Chromium keeps its own answer for a whole site and doesn't say which frame asked. Plume decides for one document, so
// the renderer helper runs this once in each main HTTPS document, before the page's own scripts. Its argument tells
// Plume when the page starts or stops needing the position. It returns the function that receives Plume's answers.
// `LocationBridge` holds the same function for WebKit, and a test compares them.
// A page can change or fake all of this. It gains nothing, because Plume decides what to send.

#ifndef PLUME_LOCATION_SCRIPT_H_
#define PLUME_LOCATION_SCRIPT_H_

#ifdef __cplusplus

namespace plume {

inline constexpr char kLocationScript[] = R"JS(
(send => {
    const box = globalThis.Geolocation?.prototype, permissions = globalThis.Permissions?.prototype;
    // A site can turn location off for its own pages. The engine's own calls then refuse.
    if (location.protocol !== 'https:' || !globalThis.isSecureContext || !box || !permissions ||
        document.featurePolicy?.allowsFeature('geolocation') === false) return;
    const {setTimeout, clearTimeout} = globalThis, now = Date.now, {query} = permissions, calls = new Map();
    let count = 0, state = 'prompt', running = false, sharp = false, live = false, last = null, watched = [];
    const become = value => {
        if (state === value) return;
        state = value;
        watched = watched.filter(item => item.deref());
        for (const item of watched) item.deref()?.dispatchEvent(new Event('change'));
    };
    const make = (type, values) => {
        // An engine can add fields, such as WebKit's floor. Its own getter would throw here, so those are unknown.
        const all = {};
        for (const [name, {get}] of Object.entries(Object.getOwnPropertyDescriptors(type.prototype)))
            if (get) all[name] = null;
        Object.assign(all, values);
        return Object.defineProperty(Object.create(type.prototype, Object.fromEntries(
            Object.entries(all).map(([name, value]) => [name, {value, enumerable: true}]))),
            'toJSON', {value: () => ({...all})});
    };
    const fault = (code, message) => make(GeolocationPositionError, {code, message});
    const tell = (callback, value) => { if (callback) queueMicrotask(() => callback(value)); };
    const rest = () => {
        if (!calls.size) {
            if (running) send(false, false);
            running = sharp = false;
            return;
        }
        const precise = [...calls.values()].some(call => call.precise);
        if (running && precise === sharp) return;
        running = true;
        live = false;
        sharp = precise;
        send(true, precise);
    };
    const drop = id => {
        clearTimeout(calls.get(id)?.timer);
        calls.delete(id);
        rest();
    };
    // The time a page allows starts once it has permission, not while the person decides.
    const limit = (id, call) => {
        if (state !== 'granted' || !(call.limit < 2 ** 31) || call.timer) return;
        call.timer = setTimeout(() => {
            if (call.once) drop(id);
            tell(call.fail, fault(3, 'Timeout expired'));
        }, call.limit);
    };
    const ask = (done, fail, options, once) => {
        if (typeof done !== 'function' || (fail != null && typeof fail !== 'function'))
            throw new TypeError('A location callback must be a function.');
        const id = ++count, precise = Boolean(options?.enableHighAccuracy);
        // While another call is listening, its newest reading is where the Mac is. The next comes only after it moves.
        const current = running && live && (sharp || !precise);
        if (last && state === 'granted' && (current || now() - last.timestamp <= Number(options?.maximumAge))) {
            tell(done, last);
            if (once) return id;
        }
        const call = {
            done, fail, once, precise,
            limit: Math.max(0, Number(options?.timeout ?? Infinity))
        };
        calls.set(id, call);
        limit(id, call);
        rest();
        return id;
    };
    const replace = (target, name, value) => Object.defineProperty(target, name,
        {value, writable: true, enumerable: true, configurable: true});
    replace(box, 'getCurrentPosition', {getCurrentPosition(success, error = null, options = {}) {
        ask(success, error, options, true);
    }}.getCurrentPosition);
    replace(box, 'watchPosition', {watchPosition(success, error = null, options = {}) {
        return ask(success, error, options, false);
    }}.watchPosition);
    replace(box, 'clearWatch', {clearWatch(id) {
        if (calls.get(id)?.once === false) drop(id);
    }}.clearWatch);
    replace(permissions, 'query', {async query(item) {
        const status = await query.call(this, item);
        if (item?.name !== 'geolocation') return status;
        watched = watched.filter(item => item.deref()).slice(-31);
        watched.push(new WeakRef(status));
        // The engine also announces its own answers, such as a refused frame. Only Plume's count here.
        status.addEventListener('change', event => { if (event.isTrusted) event.stopImmediatePropagation(); });
        return Object.defineProperty(status, 'state', {get: () => state, enumerable: true});
    }}.query);
    // Plume stops with the document. A page that comes back from history has to ask again.
    addEventListener('pageshow', event => {
        if (!event.persisted) return;
        become('prompt');
        running = false;
        last = null;
        rest();
    });
    return (kind, latitude, longitude, accuracy, altitude, altitudeAccuracy, heading, speed, timestamp) => {
        if (kind === 'allowed' || kind === 'position') become('granted');
        if (kind === 'allowed') return calls.forEach((call, id) => limit(id, call));
        const refused = kind === 'denied';
        if (kind === 'position') {
            live = true;
            last = make(GeolocationPosition, {timestamp, coords: make(GeolocationCoordinates,
                {latitude, longitude, accuracy, altitude, altitudeAccuracy, heading, speed})});
        } else if (refused) {
            become('denied');
            running = false;
            last = null;
        }
        for (const [id, call] of [...calls]) {
            clearTimeout(call.timer);
            if (refused || call.once) calls.delete(id);
            if (kind === 'position') tell(call.done, last);
            else tell(call.fail, refused ? fault(1, 'User denied Geolocation') : fault(2, 'Position unavailable'));
        }
        rest();
    };
})
)JS";

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_LOCATION_SCRIPT_H_
