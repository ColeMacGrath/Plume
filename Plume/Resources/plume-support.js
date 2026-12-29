// Plume adds this file to each Chrome extension it installs. Chromium leaves tabs, windows, toolbar buttons and
// menus to the browser around it. Plume is that browser, so these functions ask Plume instead.
// This file runs with the extension's own access and grants nothing. Plume checks every request itself.
(() => {
  'use strict';
  const roots = [globalThis.chrome, globalThis.browser].filter((root, index, all) =>
    root?.runtime?.id && all.indexOf(root) === index);
  if (!roots.length || globalThis.plumeSupport) return;
  Object.defineProperty(globalThis, 'plumeSupport', {value: true});
  const worker = typeof ServiceWorkerGlobalScope === 'function' && self instanceof ServiceWorkerGlobalScope;
  const [main] = roots;

  const ask = async (method, ...values) => {
    const reply = await fetch('https://plume-extension.invalid/' + method, {
      method: 'POST', body: JSON.stringify(values), cache: 'no-store', credentials: 'omit',
    });
    const {value, error} = await reply.json();
    if (error) throw new Error(error);
    return value ?? undefined;
  };

  // Extensions use promises and the older callbacks. A callback finds its error in runtime.lastError.
  const answer = (done, value, error) => {
    if (error) {
      for (const root of roots) {
        try {
          Object.defineProperty(root.runtime, 'lastError', {value: {message: error.message}, configurable: true});
        } catch {}
      }
    }
    try {
      if (error || value === undefined) done(); else done(value);
    } finally {
      if (error) for (const root of roots) { try { delete root.runtime.lastError; } catch {} }
    }
  };
  const replace = (space, name, value) => {
    for (const root of roots) {
      if (!root[space]) continue;
      try { Object.defineProperty(root[space], name, {value, configurable: true, enumerable: true, writable: true}); }
      catch (error) { console.warn('Plume could not supply ' + space + '.' + name, error); }
    }
  };
  const provide = (space, name, work) => replace(space, name, (...values) => {
    const done = typeof values.at(-1) === 'function' ? values.pop() : undefined;
    const result = (async () => work(...values))();
    if (!done) return result;
    result.then(value => answer(done, value), error => answer(done, undefined, error));
  });
  // Runs Chromium's own function, then tells Plume what to draw.
  const mirror = (space, name, describe = values => values) => {
    const original = main[space]?.[name]?.bind(main[space]);
    if (!original) return;
    provide(space, name, async (...values) => {
      const result = await original(...values);
      // Chromium already did it, so this is no failure of the call. Nothing about a page is named.
      await ask(space + '.' + name, ...await describe(values)).catch(() =>
        console.warn('Plume could not show the change of ' + space + '.' + name + '.'));
      return result;
    });
  };

  // Events. Plume wakes the worker with a message only for events that the extension listens to.
  const events = new Map();
  let announced;
  let attempts = 0;
  const announce = () => {
    if (announced) return;
    announced = Promise.resolve().then(() => {
      announced = undefined;
      const names = [...events].filter(([, listeners]) => listeners.size).map(([name]) => name);
      return ask('listen', worker ? 'worker' : 'page', names).then(() => { attempts = 0; }, () => {
        // Without this list no event arrives. A few later tries cover a moment when Plume was busy.
        if (attempts < 4) setTimeout(announce, 1000 * 3 ** attempts++);
      });
    });
  };
  const event = (space, name, filters = false) => {
    const listeners = new Map();
    events.set(space + '.' + name, listeners);
    replace(space, name, {
      addListener(listener, filter) {
        if (typeof listener !== 'function') throw new TypeError('A listener must be a function.');
        if (filter != null && !filters) throw new Error('This event does not support filters.');
        listeners.set(listener, filter);
        announce();
      },
      removeListener(listener) { if (listeners.delete(listener)) announce(); },
      hasListener: listener => listeners.has(listener),
      hasListeners: () => listeners.size > 0,
    });
  };
  const deliver = (name, values) => {
    for (const [listener, filter] of [...events.get(name) ?? []]) {
      // Every window of Plume is an ordinary one.
      if (filter?.windowTypes && !filter.windowTypes.includes('normal')) continue;
      try { listener(...values); } catch (error) { console.error(error); }
    }
  };
  const channel = new BroadcastChannel('plume-support');
  channel.onmessage = ({data}) => deliver(data.name, data.values);
  if (worker) {
    self.addEventListener('push', push => {
      let message;
      try { message = push.data?.json(); } catch {}
      if (typeof message?.plume !== 'string' || !Array.isArray(message.values)) return;
      push.stopImmediatePropagation();
      channel.postMessage({name: message.plume, values: message.values});
      deliver(message.plume, message.values);
    });
  }

  // Tabs.
  const pattern = text => {
    if (text === '<all_urls>') return /^(https?|file|ftp):/;
    const [, scheme, host, path] = /^(\*|[a-z-]+):\/\/([^/]*)(\/.*)$/i.exec(text) ?? [];
    if (!scheme) throw new Error('Invalid url pattern \'' + text + '\'');
    const plain = value => value.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*');
    const site = host === '*' ? '[^/]*' : host.startsWith('*.') ? '([^/]*\\.)?' + plain(host.slice(2)) : plain(host);
    return new RegExp('^' + (scheme === '*' ? 'https?' : plain(scheme)) + '://' + site + '(:\\d+)?' + plain(path) + '$');
  };
  const list = value => value === undefined ? undefined : [value].flat();
  const query = async (wanted = {}) => {
    const {tabs, current} = await ask('tabs');
    const addresses = list(wanted.url)?.map(pattern);
    const title = wanted.title === undefined ? undefined
      : new RegExp('^' + wanted.title.replace(/[.+^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*').replace(/\?/g, '.') + '$');
    const same = ['active', 'pinned', 'audible', 'highlighted', 'status', 'index', 'discarded', 'autoDiscardable',
      'groupId', 'frozen'];
    return tabs.filter(tab => same.every(key => wanted[key] === undefined || wanted[key] === tab[key])
      && (wanted.muted === undefined || wanted.muted === tab.mutedInfo.muted)
      && (wanted.windowId === undefined || (wanted.windowId === -2 ? current : wanted.windowId) === tab.windowId)
      && [wanted.currentWindow, wanted.lastFocusedWindow].every(value =>
        value === undefined || value === (tab.windowId === current))
      && (wanted.windowType === undefined || wanted.windowType === 'normal')
      && (!addresses || (tab.url !== undefined && addresses.some(address => address.test(tab.url))))
      && (!title || (tab.title !== undefined && title.test(tab.title))));
  };
  const find = id => ask('tabs.get', id);
  // Many functions take an optional tab first and mean the visible one without it.
  const chosen = async id => id ?? (await find(null)).id;
  provide('tabs', 'query', query);
  provide('tabs', 'get', find);
  provide('tabs', 'getCurrent', () => ask('tabs.getCurrent', worker ? null : location.href));
  provide('tabs', 'create', (properties = {}) => ask('tabs.create', properties.url ?? null,
    properties.active !== false, properties.windowId === -2 ? null : properties.windowId ?? null));
  provide('tabs', 'update', async (id, properties) => {
    if (typeof id === 'object' && id !== null) [id, properties] = [undefined, id];
    // An extension that believes a tab is silent or pinned goes on with the wrong idea.
    if (properties?.muted || properties?.pinned) {
      throw new Error('Plume leaves sound and pins to the person.');
    }
    const tab = await chosen(id);
    await ask('tabs.update', tab, properties ?? {});
    return find(tab);
  });
  provide('tabs', 'remove', ids => ask('tabs.remove', list(ids)));
  provide('tabs', 'highlight', async ({tabs}) => {
    const tab = (await query({currentWindow: true})).find(tab => tab.index === list(tabs)[0]);
    if (tab) await ask('tabs.update', tab.id, {active: true});
    return frame(tab?.windowId, true);
  });
  // A clear refusal, because an extension that believes a tab moved goes on with the wrong one.
  provide('tabs', 'move', async () => { throw new Error('Tabs cannot be edited right now. Plume keeps their order.'); });
  provide('tabs', 'duplicate', async id => {
    const {url} = await find(id);
    if (!url) throw new Error('This extension has no access to the address of tab ' + id + '.');
    return ask('tabs.create', url, true);
  });
  for (const name of ['reload', 'goBack', 'goForward']) {
    provide('tabs', name, async id => ask('tabs.' + name, await chosen(typeof id === 'object' ? undefined : id)));
  }
  provide('tabs', 'captureVisibleTab', (id, options) => typeof id === 'number'
    ? ask('tabs.captureVisibleTab', options ?? {}, id === -2 ? null : id)
    : ask('tabs.captureVisibleTab', id ?? options ?? {}, null));
  provide('tabs', 'getZoom', async id => ask('tabs.getZoom', await chosen(id)));
  provide('tabs', 'setZoom', async (id, factor) =>
    ask('tabs.setZoom', await chosen(factor === undefined ? undefined : id), factor ?? id));
  for (const name of ['onCreated', 'onUpdated', 'onActivated', 'onRemoved', 'onHighlighted', 'onMoved', 'onReplaced',
    'onAttached', 'onDetached', 'onZoomChange']) event('tabs', name);

  // Windows. A page asked for in its own window opens as a tab.
  const frames = async (options = {}) => {
    const {windows, tabs, current} = await ask('tabs');
    const inside = options.populate ? Map.groupBy(tabs, tab => tab.windowId) : undefined;
    return {current, windows: windows.map(window => ({
      ...window, type: 'normal', state: 'normal', alwaysOnTop: false, incognito: false,
      ...(inside ? {tabs: inside.get(window.id) ?? []} : {}),
    }))};
  };
  const frame = async (id, populate) => {
    const {current, windows} = await frames({populate});
    const window = windows.find(window => window.id === (id === undefined || id === -2 ? current : id));
    if (!window) throw new Error('No window with id: ' + id + '.');
    return window;
  };
  provide('windows', 'getAll', async options => (await frames(options ?? {})).windows);
  provide('windows', 'get', (id, options) => frame(id, options?.populate));
  provide('windows', 'getCurrent', options => frame(undefined, options?.populate));
  provide('windows', 'getLastFocused', options => frame(undefined, options?.populate));
  provide('windows', 'update', async (id, properties = {}) => {
    // Checked first, so a refused change leaves everything as it was.
    for (const [name, value] of Object.entries(properties)) {
      if (value === undefined || (name === 'focused' && value) || (name === 'state' && value === 'normal')) continue;
      throw new Error('Plume does not let extensions change ' + name + ' of a window.');
    }
    const window = await frame(id);
    if (!properties.focused) return window;
    await ask('windows.focus', window.id);
    return frame(window.id);
  });
  provide('windows', 'create', async (properties = {}) => {
    // An ordinary tab would save what the person expects to stay private.
    if (properties?.incognito) throw new Error('Plume does not open private windows for extensions.');
    if (properties?.tabId !== undefined) throw new Error('Tabs cannot be edited right now. Plume keeps their order.');
    const {window, tabs} = await ask('windows.create', list(properties?.url ?? null), properties?.focused !== false);
    return {...await frame(window), tabs};
  });
  // Only the tabs that this extension opened with the function above. The person's own tabs stay.
  provide('windows', 'remove', id => ask('windows.remove', id));
  for (const name of ['onCreated', 'onRemoved', 'onFocusChanged', 'onBoundsChanged']) event('windows', name, true);

  // The toolbar button, the menus and the pages that belong to it.
  provide('runtime', 'openOptionsPage', () => ask('runtime.openOptionsPage'));
  provide('action', 'openPopup', () => ask('action.openPopup'));
  for (const name of ['setBadgeText', 'setBadgeBackgroundColor', 'setTitle', 'setPopup', 'enable', 'disable']) {
    mirror('action', name);
  }
  event('action', 'onClicked');
  const clean = ({onclick, ...properties} = {}) => properties;
  const create = main.contextMenus?.create?.bind(main.contextMenus);
  if (create) {
    let count = 0;
    replace('contextMenus', 'create', (properties, done) => {
      const id = properties?.id ?? 'plume-' + ++count;
      create({...clean(properties), id}, () => {
        const error = main.runtime.lastError;
        if (!error) ask('contextMenus.create', {...clean(properties), id}).catch(() => {});
        if (done) answer(done, undefined, error);
      });
      return id;
    });
    mirror('contextMenus', 'update', ([id, properties]) => [id, clean(properties)]);
    mirror('contextMenus', 'remove');
    mirror('contextMenus', 'removeAll');
    event('contextMenus', 'onClicked');
  }
  event('commands', 'onCommand');
  provide('commands', 'getAll', () => ask('commands.getAll'));

  // Plume asks the person. Chromium would need a window of its own for that question.
  provide('permissions', 'request', wanted => ask('permissions.request', wanted ?? {}));

  // Plume draws the button, so it gets a small copy of each icon.
  const paint = async (details = {}) => {
    const largest = images => Object.keys(images).map(Number).filter(size => size > 0).sort((a, b) => a - b)
      .reduce((best, size) => best === undefined || (best < 32 && size > best) ? size : best, undefined);
    let source = details.imageData;
    if (source && !(source instanceof ImageData)) source = source[largest(source)];
    if (!source && details.path) {
      const path = typeof details.path === 'string' ? details.path : details.path[largest(details.path)];
      // Relative to the caller, as in Chrome. Only the extension's own files have this origin.
      const url = new URL(path, location.href);
      if (url.origin !== location.origin) return undefined;
      source = await (await fetch(url)).blob();
    }
    if (!source) return undefined;
    const image = await createImageBitmap(source);
    const canvas = new OffscreenCanvas(36, 36);
    const scale = Math.min(36 / image.width, 36 / image.height);
    const [width, height] = [image.width * scale, image.height * scale];
    canvas.getContext('2d').drawImage(image, (36 - width) / 2, (36 - height) / 2, width, height);
    const bytes = new Uint8Array(await (await canvas.convertToBlob({type: 'image/png'})).arrayBuffer());
    return btoa(String.fromCharCode(...bytes));
  };
  // Plume keeps the icon from the package when a picture can't be drawn here, such as an SVG.
  mirror('action', 'setIcon', async ([details]) =>
    [{tabId: details?.tabId, png: await paint(details).catch(() => undefined)}]);

  const kept = main.runtime.getManifest?.().plume;
  // Apps on this Mac stay out of reach. Extensions that can also work alone expect Chrome's own refusal.
  if (kept?.native) {
    const refusal = new Error('Access to the specified native messaging host is forbidden.');
    provide('runtime', 'sendNativeMessage', async () => { throw refusal; });
    replace('runtime', 'connectNative', name => {
      const list = () => {
        const all = new Set();
        return {all, event: {addListener: one => all.add(one), removeListener: one => all.delete(one),
          hasListener: one => all.has(one), hasListeners: () => all.size > 0}};
      };
      const closed = list();
      const port = {name: String(name), disconnect() {}, onMessage: list().event, onDisconnect: closed.event,
        postMessage() { throw new Error('Attempting to use a disconnected port object'); }};
      setTimeout(() => answer(() => { for (const one of closed.all) one(port); }, undefined, refusal));
      return port;
    });
  }

  // Protection settings belong to the person, in Plume's own Settings. A change is refused, never only ignored.
  if (kept?.privacy) {
    const refuse = async () => { throw new Error('This setting is controlled by the person who uses Plume.'); };
    const refused = (details, done) =>
      typeof done === 'function' ? void refuse().catch(error => answer(done, undefined, error)) : refuse();
    const setting = () => ({
      get: (details, done) => {
        const value = {value: false, levelOfControl: 'not_controllable'};
        return typeof done === 'function' ? void Promise.resolve().then(() => done(value)) : Promise.resolve(value);
      },
      set: refused,
      clear: refused,
      onChange: {addListener() {}, removeListener() {}, hasListener: () => false, hasListeners: () => false},
    });
    const group = names => Object.fromEntries(names.map(name => [name, setting()]));
    const privacy = {
      network: group(['networkPredictionEnabled', 'webRTCIPHandlingPolicy']),
      services: group([
        'alternateErrorPagesEnabled', 'autofillAddressEnabled', 'autofillCreditCardEnabled', 'passwordSavingEnabled',
        'safeBrowsingEnabled', 'safeBrowsingExtendedReportingEnabled', 'searchSuggestEnabled',
        'spellingServiceEnabled', 'translationServiceEnabled',
      ]),
      websites: group([
        'adMeasurementEnabled', 'doNotTrackEnabled', 'fledgeEnabled', 'hyperlinkAuditingEnabled',
        'protectedContentEnabled', 'referrersEnabled', 'relatedWebsiteSetsEnabled', 'thirdPartyCookiesAllowed',
        'topicsEnabled',
      ]),
    };
    for (const root of roots) {
      if (!root.privacy) Object.defineProperty(root, 'privacy', {value: privacy, configurable: true, enumerable: true});
    }
  }
  announce();
})();
