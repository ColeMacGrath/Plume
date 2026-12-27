import { drawSite, sites } from './pages.js';

const make = (tag, name, parent, text) => {
  const element = document.createElement(tag);
  if (name) element.className = name;
  if (text) element.textContent = text;
  parent?.append(element);
  return element;
};
/** The pages are drawn for a phone. In a window their words are smaller. */
const ZOOM = 0.82;
const wait = seconds => new Promise(done => setTimeout(done, seconds * 1000));

/**
 * Plume's window on a Mac: tabs to choose, spaces to change and split view by dragging. Its sizes are those of the app.
 * The sidebar is made of real buttons, so it works with the keyboard too. Only the made-up pages are drawn.
 */
export class MacWindow {
  #lift = null;
  #isHidden = false;
  #pages = new Map();

  constructor(element, { words, calm, dark }) {
    Object.assign(this, { element, words, calm, dark });
    this.spaces = [
      { name: words.personal, color: [0.1, 0.44, 0.42], pins: ['fieldnotes', 'orchard', 'tidewater'], tabs: ['longshadows', 'fieldnotes', 'tidewater'], at: 'tab0', split: null },
      { name: words.work, color: [0.43, 0.3, 0.72], pins: ['tidewater'], tabs: ['orchard', 'longshadows'], at: 'tab0', split: null },
    ];
    this.now = 0;
    const live = make('div', 'live-window', element);
    this.side = make('div', 'side', live);
    this.area = make('div', 'area', live);
    this.guide = make('div', 'guide', live);
    make('i', '', this.guide); make('i', '', this.guide);
    this.cursor = make('span', 'cursor', live);
    this.cursor.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 3l14 11.200-6.300.7 3.500 6.900-2.700 1.300-3.400-7L5 20.600z" fill="#111" stroke="#fff" stroke-width="1.500" stroke-linejoin="round"/></svg>';
    this.live = live;
    this.#side();
    this.#area();
    dark.changed(() => { this.#pages.clear(); this.#area(); });
    let width = element.clientWidth;
    new ResizeObserver(() => {
      if (Math.abs(element.clientWidth - width) < 2) return;
      width = element.clientWidth;
      this.#pages.clear();
      this.#area();
    }).observe(element);
    element.classList.add('ready');
  }

  get space() { return this.spaces[this.now]; }
  #site(key, space = this.space) { return key && (key.startsWith('pin') ? space.pins[+key.slice(3)] : space.tabs[+key.slice(3)]); }
  /** Points of the app in one pixel of the page. */
  get #point() { return this.element.clientWidth / parseFloat(getComputedStyle(this.element).getPropertyValue('--wide')); }

  // MARK: What a visitor can do

  choose(key) {
    const space = this.space;
    if (space.split?.includes(key)) space.active = key;
    else { space.at = key; space.split = null; }
    this.#side();
    this.#area();
  }

  split(key, isRight = true) {
    const space = this.space, other = space.at === key ? (key === 'tab0' ? 'tab1' : 'tab0') : space.at;
    space.split = isRight ? [other, key] : [key, other];
    this.#side();
    this.#area();
  }

  close(key) {
    const space = this.space, index = +key.slice(3);
    if (space.tabs.length < 2) return;
    space.tabs.splice(index, 1);
    space.split = null;
    space.at = `tab${Math.min(index, space.tabs.length - 1)}`;
    this.#side();
    this.#area();
  }

  change(space) {
    const isLater = space > this.now;
    this.now = space;
    this.#side();
    this.#area();
    if (!this.calm.on) this.side.querySelector('.lists').animate([{ translate: `${isLater ? 40 : -40}% 0`, opacity: 0 }, {}], { duration: 420, easing: 'cubic-bezier(.2,.8,.2,1)' });
  }

  hide(isHidden = !this.#isHidden) {
    if (this.#isHidden === isHidden) return;
    this.#isHidden = isHidden;
    this.live.classList.toggle('whole', isHidden);
    this.#area();
  }

  reset() {
    this.hide(false);
    this.spaces[0].tabs = ['longshadows', 'fieldnotes', 'tidewater'];
    this.spaces[0].at = 'tab0';
    this.spaces[0].split = null;
    this.now = 0;
    this.#side();
    this.#area();
  }

  // MARK: Sidebar

  #icon(id, parent) {
    const icon = make('span', 'mono', parent, sites[id].letter);
    icon.style.background = sites[id].icon;
    return icon;
  }

  #side() {
    const { space, words } = this, focus = this.side.contains(document.activeElement) ? document.activeElement.dataset.key : null;
    this.side.replaceChildren();
    const top = make('div', 'lights', this.side);
    for (let i = 0; i < 3; i++) make('i', '', top);
    const shown = sites[this.#site(space.active && space.split ? space.active : space.at)];
    this.live.style.setProperty('--page', shown.ground);
    const card = make('div', 'site', this.side);
    make('b', '', card, shown.name);
    make('span', '', card, shown.host);
    const lists = make('div', 'lists', this.side);
    make('p', 'name', lists, space.name);
    const isNow = key => space.split ? space.split.includes(key) : space.at === key;
    const button = (name, key, parent) => {
      const item = make('button', name, parent);
      item.type = 'button';
      item.dataset.key = key;
      item.setAttribute('aria-pressed', isNow(key));
      item.addEventListener('click', () => this.#lift?.moved || this.choose(key));
      item.addEventListener('pointerdown', event => this.#grab(event, key, item));
      return item;
    };
    const pins = make('div', 'pins', lists);
    space.pins.forEach((id, i) => {
      const tile = button('tile', `pin${i}`, pins);
      tile.setAttribute('aria-label', sites[id].name);
      this.#icon(id, tile);
    });
    const rows = make('div', 'rows', lists);
    space.tabs.forEach((id, i) => {
      const row = make('div', 'row', rows), tab = button('tab', `tab${i}`, row);
      this.#icon(id, tab);
      make('span', 'title', tab, sites[id].title);
      if (space.tabs.length < 2) return;
      const close = make('button', 'close', row);
      close.type = 'button';
      close.setAttribute('aria-label', `${words.closeTab}: ${sites[id].name}`);
      close.addEventListener('click', () => this.close(`tab${i}`));
    });
    const foot = make('div', 'foot', this.side), dots = make('div', 'dots', foot);
    this.spaces.forEach((one, i) => {
      const dot = make('button', 'dot', dots);
      dot.type = 'button';
      dot.dataset.key = `space${i}`;
      dot.setAttribute('aria-label', one.name);
      dot.setAttribute('aria-pressed', i === this.now);
      dot.style.setProperty('--tint', `rgb(${one.color.map(v => Math.round(v * 255)).join(' ')})`);
      dot.addEventListener('click', () => this.change(i));
    });
    if (focus) this.side.querySelector(`[data-key="${focus}"]`)?.focus({ preventScroll: true });
  }

  // MARK: Pages

  #area() {
    const { space } = this, keys = space.split ?? [space.at], wide = parseFloat(getComputedStyle(this.element).getPropertyValue('--wide'));
    const height = this.element.clientHeight / this.#point, whole = wide - (this.#isHidden ? 0 : 248), width = space.split ? (whole - 8) / 2 : whole;
    const next = make('div', 'panes');
    for (const key of keys) {
      const id = this.#site(key), pane = make('div', 'pane', next);
      pane.style.background = sites[id].ground;
      pane.append(this.#page(id, Math.round(width), height));
    }
    const before = this.area.lastElementChild;
    this.area.append(next);
    if (!before) return;
    if (this.calm.on) return before.remove();
    next.animate([{ opacity: 0 }, {}], { duration: 260, easing: 'ease-out' }).finished.then(() => before.remove(), () => before.remove());
  }

  #page(id, width, height) {
    const name = `${id} ${width}`, scale = Math.min(3, this.#point * Math.max(2, devicePixelRatio));
    // The same page may stand on both sides, so each side gets its own copy.
    if (!this.#pages.has(name)) this.#pages.set(name, drawSite(id, { width: width / ZOOM, height: height / ZOOM, railWidth: 0, top: 12 }, scale * ZOOM).canvas);
    const from = this.#pages.get(name), page = document.createElement('canvas');
    page.width = from.width;
    page.height = Math.min(from.height, Math.round(height * scale));
    page.getContext('2d').drawImage(from, 0, 0);
    page.setAttribute('aria-hidden', 'true');
    return page;
  }

  // MARK: Dragging a tab onto the page

  #grab(event, key, item) {
    if (event.button || this.playing) return;
    const start = [event.clientX, event.clientY], id = event.pointerId;
    this.#lift = { key, moved: false };
    const move = e => {
      if (e.pointerId !== id) return;
      if (!this.#lift.moved) {
        if (Math.hypot(e.clientX - start[0], e.clientY - start[1]) < 6) return;
        this.#lift.moved = true;
        this.#raise(item);
      }
      this.#carry(e.clientX, e.clientY);
    };
    const end = e => {
      if (e.pointerId !== id) return;
      removeEventListener('pointermove', move);
      removeEventListener('pointerup', end);
      removeEventListener('pointercancel', end);
      if (this.#lift.moved) this.#drop(e.type === 'pointerup');
      setTimeout(() => { this.#lift = null; });
    };
    addEventListener('pointermove', move);
    addEventListener('pointerup', end);
    addEventListener('pointercancel', end);
  }

  #raise(item) {
    this.ghost = item.cloneNode(true);
    this.ghost.classList.add('lifted');
    this.ghost.removeAttribute('data-key');
    this.ghost.tabIndex = -1;
    this.live.append(this.ghost);
    this.live.classList.add('carrying');
  }

  #carry(x, y) {
    const whole = this.live.getBoundingClientRect(), page = this.area.getBoundingClientRect();
    this.ghost.style.left = `${x - whole.left}px`;
    this.ghost.style.top = `${y - whole.top}px`;
    const isOver = x > page.left && x < page.right && y > page.top && y < page.bottom;
    this.half = isOver ? Number(x > (page.left + page.right) / 2) : null;
    this.guide.dataset.half = this.half ?? '';
  }

  #drop(isMeant = true) {
    const { half } = this, { key } = this.#lift;
    this.ghost.remove();
    this.live.classList.remove('carrying');
    this.guide.dataset.half = '';
    if (isMeant && half !== null) this.split(key, half === 1);
  }

  // MARK: Showing it

  /** Plays one of the tries with a pointer of its own. A visitor who touches the window takes over. */
  async play(name, button) {
    const turn = this.playing = {};
    const goes = () => this.playing === turn;
    button?.setAttribute('aria-pressed', 'true');
    this.reset();
    const at = (x, y) => { this.cursor.style.left = `${x}px`; this.cursor.style.top = `${y}px`; };
    const middle = selector => {
      const a = this.live.getBoundingClientRect(), b = this.live.querySelector(selector).getBoundingClientRect();
      return [b.left - a.left + b.width / 2, b.top - a.top + b.height / 2, a.left, a.top];
    };
    const steps = {
      split: async () => {
        const [x, y, left, top] = middle('[data-key="tab2"]'), wide = this.live.clientWidth, tall = this.live.clientHeight;
        at(x, y);
        await wait(0.75); if (!goes()) return;
        this.#lift = { key: 'tab2', moved: true };
        this.#raise(this.side.querySelector('[data-key="tab2"]'));
        this.ghost.classList.add('glides');
        this.#carry(left + x, top + y);
        await wait(0.25); if (!goes()) return;
        at(wide * 0.82, tall * 0.46);
        this.#carry(left + wide * 0.82, top + tall * 0.46);
        await wait(1.05); if (!goes()) return;
        this.#drop();
        this.#lift = null;
        await wait(1.6);
      },
      spaces: async () => {
        for (const i of [1, 0]) {
          at(...middle(`[data-key="space${i}"]`));
          await wait(0.85); if (!goes()) return;
          this.change(i);
          await wait(1.5); if (!goes()) return;
        }
      },
      hide: async () => {
        await wait(0.3); if (!goes()) return;
        this.hide(true);
        await wait(2); if (!goes()) return;
        this.hide(false);
        await wait(0.8);
      },
    };
    if (this.calm.on) {
      ({ split: () => this.split('tab2'), spaces: () => this.change(1), hide: () => this.hide(true) })[name]();
    } else {
      this.live.classList.toggle('shown', name !== 'hide');
      await steps[name]();
    }
    if (goes()) this.stop();
    button?.setAttribute('aria-pressed', 'false');
  }

  /** Ends the show and leaves the window to the visitor. */
  stop() {
    this.playing = null;
    this.live.classList.remove('shown');
    if (this.ghost?.isConnected && this.#lift) { this.#drop(false); this.#lift = null; }
  }
}

/** Connects the window with the buttons beside it. It shows itself once, when it is first seen. */
export function presentMac(element, options) {
  const mac = new MacWindow(element, options), buttons = [...element.closest('section').querySelectorAll('[data-show]')];
  for (const button of buttons) button.addEventListener('click', () => {
    for (const other of buttons) other.setAttribute('aria-pressed', 'false');
    mac.stop();
    mac.play(button.dataset.show, button);
  });
  let isUsed = false;
  const take = () => {
    isUsed = true;
    if (mac.playing) mac.stop();
  };
  for (const kind of ['pointerdown', 'keydown']) element.addEventListener(kind, take, { capture: true });
  if (options.calm.on) return;
  const seen = new IntersectionObserver(([entry]) => {
    if (!entry.isIntersecting) return;
    seen.disconnect();
    setTimeout(() => isUsed || mac.playing || mac.play('split', buttons[0]), 500);
  }, { threshold: 0.7 });
  seen.observe(element);
}
