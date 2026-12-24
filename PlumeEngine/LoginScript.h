// Plume's fixed rules for finding and filling a login, the same as LoginFields in the app.
//
// The renderer helper runs this only after a focus change in the main HTTPS document, or for a decision the person
// made in Plume. Names and passwords travel as arguments and never become source text.

#ifndef PLUME_LOGIN_SCRIPT_H_
#define PLUME_LOGIN_SCRIPT_H_

#ifdef __cplusplus

namespace plume {

inline constexpr char kLoginScript[] = R"JS(
(() => {
    const tokens = field => (field.getAttribute('autocomplete') || '').toLowerCase().split(/\s+/);
    const other = field => tokens(field).some(token =>
        token === 'new-password' || token === 'one-time-code' || token.startsWith('cc-'));
    const shown = field => {
        const box = field.getBoundingClientRect();
        const wide = Math.max(innerWidth, document.documentElement.scrollWidth);
        if (field.disabled || field.readOnly || box.width < 40 || box.height < 12 ||
            box.right + scrollX <= 0 || box.bottom + scrollY <= 0 || box.x + scrollX >= wide ||
            !field.checkVisibility({opacityProperty: true, visibilityProperty: true})) return false;
        // A page can also hide a field from the eye and leave it in place.
        let solid = 1;
        for (let node = field; node; node = node.assignedSlot || node.parentElement || node.getRootNode().host) {
            const style = getComputedStyle(node);
            solid *= style.opacity;
            if (solid < 0.3 || (style.clipPath !== 'none' && node === field) ||
                /opacity\((0*\.[0-2]\d*|0+)\)/.test(style.filter)) return false;
        }
        return true;
    };
    // Whether something else covers the whole field. Its own label may lie on top.
    const reachable = field => {
        const box = field.getBoundingClientRect(), y = box.y + box.height / 2;
        // Scrolling can still bring it on screen, where the person sees it.
        if (y < 0 || y > innerHeight || box.right < 0 || box.x > innerWidth) return true;
        return [box.x + 8, box.x + box.width / 2, box.right - 8].some(x => {
            const top = field.getRootNode().elementFromPoint(x, y);
            return top === field || top?.closest?.('label')?.control === field;
        });
    };
    const login = () => {
        let field = document.activeElement;
        while (field?.shadowRoot?.activeElement) field = field.shadowRoot.activeElement;
        if (!(field instanceof HTMLInputElement) || !shown(field) || other(field)) return null;
        const scope = field.form ? field.form.elements : field.getRootNode().querySelectorAll('input');
        if (scope.length > 500) return null;
        const all = [...scope].filter(node => node instanceof HTMLInputElement && shown(node));
        const texts = all.filter(node => ['text', 'email', 'tel'].includes(node.type) && !other(node));
        const secrets = all.filter(node => node.type === 'password');
        const usable = secrets.filter(node => !other(node));
        const known = usable.filter(node => tokens(node).includes('current-password'));
        // Two unnamed passwords mean a new account or a password change.
        const secret = known.length === 1 ? known[0] : secrets.length === 1 ? usable[0] : null;
        let name = null;
        if (secret) {
            const before = texts.filter(node =>
                node.compareDocumentPosition(secret) & Node.DOCUMENT_POSITION_FOLLOWING);
            // A form that asks for more than a name is probably a new account.
            if (known.length !== 1 && before.length > 2) return null;
            name = before.find(node => tokens(node).includes('username')) || before.at(-1) || null;
        } else if (!secrets.length && texts.includes(field) && tokens(field).includes('username')) {
            name = field;
        }
        return field === secret || field === name ? {field, name, secret: secret || null} : null;
    };
    const everything = () => {
        let field = document.activeElement;
        while (field?.shadowRoot?.activeElement) field = field.shadowRoot.activeElement;
        const scope = field?.form ? field.form.elements : (field?.getRootNode() || document).querySelectorAll('input');
        return scope.length > 500 ? [] : [...scope].filter(node => node instanceof HTMLInputElement);
    };
    const write = (field, text) => {
        field.focus({preventScroll: true});
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(field, text);
        field.dispatchEvent(new InputEvent('input',
            {bubbles: true, composed: true, inputType: 'insertReplacementText'}));
        field.dispatchEvent(new Event('change', {bubbles: true}));
    };
    let filling = false, offered = null;
    return {
        find() {
            // The focus also returns after Touch ID, which must not change what was offered.
            if (filling || !navigator.userActivation.isActive) return null;
            const found = login();
            offered = found && [found.name, found.secret].every(node => !node || reachable(node)) ? found : null;
            if (!offered) return null;
            const box = found.field.getBoundingClientRect(), lens = window.visualViewport;
            return [(box.x - lens.offsetLeft) * lens.scale, (box.y - lens.offsetTop) * lens.scale,
                box.width * lens.scale, box.height * lens.scale, !!found.name, !!found.secret];
        },
        // Another password field anywhere on screen means the login is still open.
        asks() {
            return [...document.querySelectorAll('input[type=password]')].slice(0, 50).some(shown);
        },
        // Reads what was typed only as the person submits it.
        collect() {
            const all = everything();
            const secrets = all.filter(node => node.type === 'password' && node.value && shown(node) &&
                !tokens(node).some(token => token === 'one-time-code' || token.startsWith('cc-')));
            const texts = all.filter(node => ['text', 'email', 'tel'].includes(node.type) && node.value);
            const user = texts.find(node => tokens(node).includes('username'));
            if (!secrets.length) return user && login()?.name === user ? [user.value, '', location.origin] : null;
            const current = secrets.filter(node => tokens(node).includes('current-password'));
            const last = secrets.at(-1);
            // A new password has to be typed twice. Otherwise only a named current one is clear.
            const secret = secrets.length === 1 || last.value === secrets.at(-2).value ? last :
                current.length === 1 && secrets.length === 2 ? secrets.find(node => node !== current[0]) : null;
            if (!secret) return null;
            const before = texts.filter(node => shown(node) && !other(node) &&
                node.compareDocumentPosition(secrets[0]) & Node.DOCUMENT_POSITION_FOLLOWING);
            const name = user || before.findLast(node => node.type === 'email') || before.at(-1);
            return [name ? name.value : '', secret.value, location.origin];
        },
        fill(name, secret, origin) {
            // The page may have moved to another site since the person decided, or swapped the fields.
            const found = location.origin === origin ? login() : null;
            if (!found || !offered || found.name !== offered.name || found.secret !== offered.secret) return false;
            // Moving between the fields must not offer the login again.
            filling = true;
            if (found.name && name) write(found.name, name);
            if (found.secret && secret) write(found.secret, secret);
            filling = false;
            return true;
        }
    };
})()
)JS";

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_LOGIN_SCRIPT_H_
