import { Spring } from '../core/spring.js';
import { Drop } from './drop.js';
import { Feel } from './feel.js';
import { BarGeometry, StripGeometry, rect } from './geometry.js';
import { sites } from './pages.js';

const controls = ['spaces', 'main', 'tabs'];
const mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t);
const inside = ([x, y], f, room = 0) => Math.abs(x - f.x) < f.w / 2 + room && Math.abs(y - f.y) < f.h / 2 + room;
const red = [0.976, 0.192, 0.204, 0.97];
let tabs = 0;

/**
 * The state of the interface and what a touch means, as `Stage` in the app. It knows nothing about drawing. A touch
 * comes in as `down`, `move` and `up` with a point in the points of the screen, from a visitor or from a scene.
 */
export class Stage {
  drops = { spaces: new Drop(), tabs: new Drop(), main: new Drop(), panel: new Drop(), key: new Drop() };
  strip = null;
  isOpen = false;
  hover = null;
  isFurther = false;
  over = null;
  card = null;
  grid = null;
  toast = null;
  isHidden = false;
  touch = null;
  reveal = null;
  /** 0 to 1 while a page loads, otherwise null. */
  loading = null;
  finger = [0, 0, 0];
  fades = [];
  #slide = new Spring(0, ...Feel.page, 0.3);
  #held = new Drop();
  #dim = new Spring(0, 0.35, 1, 0.002);
  #openness = new Spring(0, ...Feel.drop, 0.003);
  #timers = [];
  #feel = Feel.drop;

  /** `measure` gives the width of the words on the main button. `calm` says whether to avoid big movements. */
  constructor(shape, { words, measure, calm }) {
    Object.assign(this, { words, measure, calm });
    this.spaces = [
      { name: words.personal, letter: words.personal[0], color: [0.1, 0.44, 0.42], tabs: ['fieldnotes', 'tidewater', 'longshadows', 'orchard'].map(newTab), current: 0 },
      { name: words.work, letter: words.work[0], color: [0.43, 0.3, 0.72], tabs: ['tidewater', 'orchard'].map(newTab), current: 1 },
      { name: words.privateBrowsing, symbol: 'masks', color: [0.36, 0.33, 0.47], tabs: [newTab(null)], current: 0, isPrivate: true },
    ];
    this.at = 0;
    this.setShape(shape);
  }

  /** Starts a scene: the first space with its four tabs and this one in front. */
  begin(site) {
    this.closeEverything();
    this.at = 0;
    this.space.tabs = ['fieldnotes', 'tidewater', 'longshadows', 'orchard'].map(newTab);
    this.space.current = Math.max(0, this.space.tabs.findIndex(tab => tab.site === site));
    this.#settle(Feel.drop);
  }

  setShape(shape) {
    this.shape = shape;
    this.closeEverything();
    this.#settle(Feel.drop);
    for (const drop of Object.values(this.drops)) drop.snap();
  }

  // MARK: What is on screen

  get space() { return this.spaces[this.at]; }
  get tab() { return this.space.tabs[this.space.current]; }
  get bar() { return new BarGeometry(this.shape, this.measure(this.label.text) + 64); }
  get slide() { return this.#slide.value; }
  get dim() { return this.#dim.value; }
  get openness() { return this.#openness.value; }
  get held() { return this.#held.frame; }
  get isPill() { return this.isHidden && !this.isOpen && !this.card && !this.toast && !this.grid && !this.touch; }
  get stripGeometry() { return this.strip && new StripGeometry(this.strip.items.length, this.strip.control, this.bar); }
  get isPlus() { return this.grid === 'card' && !this.toast; }

  /** The tab beside this one: -1 before, 1 after. */
  beside(step) { return this.space.tabs[this.space.current + step] ?? null; }

  get slideTarget() { return this.slide < 0 ? this.beside(1) : this.beside(-1); }

  get label() {
    if (this.toast) return { symbol: 'check', text: this.toast };
    if (this.isSlideArmed && this.slide < 0 && !this.beside(1)) return { symbol: 'plus', text: this.words.newTab };
    const tab = this.isSlideArmed ? this.slideTarget : this.tab;
    if (!tab?.site) return { symbol: 'search', text: this.words.search };
    return { symbol: this.loading !== null ? 'close' : 'slider', text: sites[tab.site].host };
  }

  items(control) {
    const w = this.words, item = (action, title, symbol, more) => ({ action, title, symbol, ...more });
    const list = this.space.tabs, close = item('close', w.closeTab, 'close', { isRed: true, further: list.length > 1 && item('closeAll', w.closeAll, 'closeAll', { isRed: true }) });
    if (control === 'spaces') return this.spaces.map((space, index) => item('space', space.name, space.symbol, { space, index }));
    if (control === 'tabs') {
      const shown = list.map((tab, index) => item('tab', sites[tab.site]?.name ?? w.newTab, 'plus', { tab, index })).slice(-5);
      return list.length > 1 || this.tab.site ? [...shown, close] : shown;
    }
    const always = [item('newTab', w.newTab, 'plus'), item('more', w.more, 'more')];
    return this.tab.site ? [item('reload', w.reload, 'reload'), item('share', w.share, 'share'), item('copy', w.copy, 'copy'), ...always, close] : always;
  }

  // MARK: Colors

  get isDark() { return this.prefersDark || !!this.space.isPrivate; }

  /** The glass of the buttons takes a little of the space's color. */
  #tint(kind) {
    const { color } = this.space, dark = this.isDark;
    if (kind === 'key') return [...(dark ? mix(color, [1, 1, 1], 0.06) : color), 0.96];
    if (kind === 'over') return [...mix(dark ? [0.1, 0.16, 0.17] : [0.92, 0.95, 0.95], color, 0.66), 0.88];
    if (kind === 'panel') return dark ? [...mix([0.075, 0.11, 0.13], color, 0.1), 0.86] : [...mix([0.955, 0.972, 0.97], color, 0.13), 0.9];
    return dark ? [...mix([0.085, 0.12, 0.14], color, 0.24), 0.85] : [...mix([0.93, 0.955, 0.95], color, 0.19), 0.8];
  }

  // MARK: Places

  #frame(control) {
    const bar = this.bar, rest = bar.rest(control);
    if (this.isPill) {
      const pill = bar.pill(this.measure(this.label.text) * 0.87 + 34);
      return control === 'main' ? pill : rect(pill.x, pill.y, 16, 16);
    }
    if (this.card) {
      if (control === 'main') return bar.card(this.cardHeight);
      return { ...rest, x: rest.x + (bar.rail ? 110 : 0), y: rest.y + (bar.rail ? 0 : 120) };
    }
    const sized = (frame, by) => rect(frame.x, frame.y, frame.w + by, frame.h + by);
    const base = control === 'main' && this.isPlus ? bar.plus : rest;
    if (this.over === control) return sized(base, 10);
    if (this.isOpen && this.strip?.control === control) {
      const frame = rect(base.x, base.y, base.w * 0.94, base.h * 0.94);
      if (this.touch?.mode === 'menu') {
        const dx = this.touch.last[0] - frame.x, dy = this.touch.last[1] - frame.y, far = Math.max(1, Math.hypot(dx, dy));
        frame.x += dx / far * Math.min(far, 160) * 0.04;
        frame.y += dy / far * Math.min(far, 160) * 0.04;
      }
      return frame;
    }
    if (this.touch?.control === control && this.touch.mode === 'waiting') return sized(base, 8);
    return base;
  }

  get cardHeight() {
    if (this.card === 'more') return 361;
    if (this.card === 'closeAll') return 176;
    return 68 + 56 * this.cardSites.length + 8;
  }

  get cardSites() {
    return Object.keys(sites);
  }

  get keyWidth() {
    const item = this.strip.items[this.hover ?? this.lastHover ?? 0], shown = this.isFurther && item.further || item;
    return Math.min(Math.max(shown.title.length * 7.6 + 30, 68), 168);
  }

  /** Sends every drop to the place that fits the state. */
  #settle(feel = this.#feel) {
    this.#feel = feel;
    const calm = this.calm?.on ? Feel.calm : feel, { drops } = this, hidden = this.isPill || !!this.card;
    for (const control of controls) {
      const tint = this.#tint(this.over === control ? 'over' : control === 'main' && this.card ? 'panel' : 'bar');
      drops[control].to(this.#frame(control), tint, control !== 'main' && hidden ? 0 : 1, calm);
    }
    this.#dim.target = this.card ? 0.22 : this.isOpen ? 0.12 : 0;
    this.#openness.tune(...calm);
    this.#openness.target = this.isOpen ? 1 : 0;
    const geometry = this.stripGeometry;
    if (!geometry) return;
    const [ax, ay] = [drops[this.strip.control].frame.x, drops[this.strip.control].frame.y];
    drops.panel.to(this.isOpen ? geometry.panel : rect(ax, ay, 24, 24, 12), this.#tint(this.isOpen ? 'panel' : 'bar'), this.isOpen ? 1 : 0, calm);
    const index = Math.min(this.hover ?? this.lastHover ?? 0, geometry.slots.length - 1), isUp = this.hover !== null;
    const item = this.strip.items[index], [sx, sy] = geometry.slots[index];
    const tucked = this.isOpen ? rect(sx, sy, 30, 30) : rect(ax, ay, 16, 16);
    drops.key.to(isUp ? geometry.key(index, this.keyWidth, this.isFurther && !!item.further) : tucked,
      isUp ? (item.isRed ? red : this.#tint('key')) : this.#tint(this.isOpen ? 'panel' : 'bar'), isUp ? 1 : 0, calm);
  }

  // MARK: Time

  #after(seconds, action) {
    const timer = { left: seconds, action };
    this.#timers.push(timer);
    return () => { this.#timers = this.#timers.filter(other => other !== timer); };
  }

  /** Moves everything on. Returns true while something still moves. */
  step(seconds) {
    for (const timer of [...this.#timers]) {
      timer.left -= seconds;
      if (timer.left > 0) continue;
      this.#timers = this.#timers.filter(other => other !== timer);
      timer.action();
    }
    let moving = this.#timers.length > 0;
    for (const drop of Object.values(this.drops)) moving = drop.step(seconds) || moving;
    for (const spring of [this.#slide, this.#dim, this.#openness]) moving = spring.step(seconds) || moving;
    if (this.grid) moving = this.#held.step(seconds) || moving;
    if (this.strip) {
      this.strip.items.forEach((_, i) => {
        const goal = this.hover === i ? 0 : 1, now = this.fades[i] ?? 1;
        this.fades[i] = now + (goal - now) * (1 - Math.exp(-seconds * 20));
        moving ||= Math.abs(goal - now) > 0.01;
      });
      if (!this.isOpen && this.#openness.value < 0.02 && !this.touch) { this.strip = null; this.lastHover = 0; }
    }
    if (this.reveal) {
      this.reveal.time += seconds / (this.calm?.on ? 0.01 : Feel.circle);
      moving = true;
      if (this.reveal.time >= 1) this.reveal = null;
    }
    if (this.loading !== null) {
      this.loading += seconds * (this.loading < 0.7 ? 1.3 : 0.6);
      moving = true;
      if (this.loading >= 1.06) { this.loading = null; this.#settle(Feel.drop); }
    }
    if (this.grid === 'closing' && !this.#held.step(0)) { this.grid = null; this.#settle(Feel.drop); }
    if (this.#sliding && !this.#slide.moving) this.#finishSlide();
    const goal = this.touch && this.touch.control ? 1 : 0;
    this.finger[2] += (goal - this.finger[2]) * (1 - Math.exp(-seconds * 14));
    return moving || Math.abs(goal - this.finger[2]) > 0.01;
  }

  // MARK: Touches

  #control(point) {
    return controls.find(control => inside(point, this.bar.rest(control), control === 'main' ? 2 : 9)) ?? null;
  }

  /** Whether a touch here belongs to Plume and not to the page. */
  isOwn(point) {
    return !!(this.card || this.grid || this.strip?.isSticky && this.isOpen || this.#control(point));
  }

  /** Whether a finger here slides along Plume's own controls. Elsewhere a movement scrolls the website instead. */
  isGesture(point) {
    if (this.card) return false;
    return !!this.#control(point) || !!(this.strip?.isSticky && this.isOpen && inside(point, this.stripGeometry.panel));
  }

  down(point) {
    this.#finishReveal();
    this.#finishSlide();
    this.finger = [...point, this.finger[2]];
    const touch = this.touch = { start: point, last: point, mode: 'spent', control: null, velocity: 0 };
    if (this.card) { touch.mode = 'card'; return; }
    if (this.strip?.isSticky && this.isOpen) {
      if (inside(point, this.stripGeometry.panel)) { touch.mode = 'pick'; touch.control = this.strip.control; this.#pick(point); } else this.closeStrip();
      return;
    }
    const control = this.grid === 'card' && this.isPlus && inside(point, this.bar.plus, 4) ? 'main' : this.#control(point);
    if (!control) {
      touch.mode = this.grid ? 'grid' : 'page';
      touch.scroll = this.tab.scroll;
      return;
    }
    Object.assign(touch, { mode: 'waiting', control, wasPill: this.isPill });
    if (touch.wasPill) this.isHidden = false;
    this.#settle(Feel.key);
    if (control === 'spaces' || !this.grid) touch.cancel = this.#after(Feel.hold, () => this.touch === touch && touch.mode === 'waiting' && this.#openStrip(control, false));
  }

  move(point, seconds = 1 / 60) {
    const { touch } = this;
    if (!touch) return;
    const dx = point[0] - touch.start[0], dy = point[1] - touch.start[1];
    touch.velocity = [0, 1].map(i => touch.velocity?.[i] * 0.4 + (point[i] - touch.last[i]) / Math.max(seconds, 0.004) * 0.6 || 0);
    touch.last = point;
    this.finger = [...point, this.finger[2]];
    if (touch.mode === 'waiting' && Math.hypot(dx, dy) > Feel.slop) this.#decide(dx, dy);
    if (touch.mode === 'menu') this.#updateHover();
    else if (touch.mode === 'pick') this.#pick(point);
    else if (touch.mode === 'slide') this.#moveSlide(dx);
    else if (touch.mode === 'lift') this.#moveLift(Feel.follow);
    else if (touch.mode === 'page') this.scroll(touch.scroll - dy);
  }

  up() {
    const { touch } = this;
    if (!touch) return;
    touch.cancel?.();
    this.touch = null;
    const { mode, control } = touch;
    if (mode === 'menu') this.#endStrip(touch);
    else if (mode === 'pick') { if (this.hover !== null) this.#fire(this.hover, this.isFurther); }
    else if (mode === 'slide') this.#endSlide(touch);
    else if (mode === 'lift') touch.start[1] - touch.last[1] < 60 || touch.velocity[1] > 500 ? this.closeGrid() : this.#openCard();
    else if (mode === 'waiting') { this.#settle(Feel.drop); if (!touch.wasPill) this.tap(control); }
    else if (mode === 'card') this.#tapCard(touch.last);
    else if (mode === 'grid') this.#tapGrid(touch.last);
  }

  /** The system took the touch away. */
  cancel() {
    const { touch } = this;
    if (!touch) return;
    touch.cancel?.();
    this.touch = null;
    this.over = null;
    this.isSlideArmed = false;
    this.#slide.target = 0;
    if (touch.mode === 'lift') this.closeGrid();
    this.closeStrip();
    this.#settle(Feel.drop);
  }

  #decide(dx, dy) {
    const { touch } = this;
    touch.cancel?.();
    if (touch.control === 'main' && !this.grid) {
      if (Math.abs(dx) > Math.abs(dy)) { touch.mode = 'slide'; this.toast = null; return; }
      if (-dy > Math.abs(dx)) { this.#startLift(); return; }
    }
    if (touch.control === 'spaces' || !this.grid) this.#openStrip(touch.control, false);
    else touch.mode = 'spent';
  }

  tap(control) {
    const { x, y } = this.bar.rest(control);
    if (control === 'spaces') this.#openStrip('spaces', true);
    else if (control === 'tabs') this.grid ? this.closeGrid() : this.openGrid();
    else if (this.grid) this.newTab([x, y]);
    else this.openCard('search');
  }

  // MARK: The strip

  #openStrip(control, isSticky) {
    this.strip = { control, items: this.items(control), isSticky };
    this.hover = null;
    this.lastHover = 0;
    this.fades = [];
    if (this.touch && !isSticky) this.touch.mode = 'menu';
    // It starts as a small drop inside its button.
    this.drops.panel.forget();
    this.drops.key.forget();
    this.#openness.snap(0);
    this.isOpen = false;
    this.#settle(Feel.drop);
    this.isOpen = true;
    this.isHidden = false;
    this.#settle(Feel.drop);
  }

  closeStrip() {
    if (!this.strip) return;
    this.strip.isSticky = false;
    this.isOpen = false;
    this.#setHover(null, false, true);
    this.#settle(Feel.drop);
  }

  #setHover(index, isFurther = false, silent = false) {
    if (index === this.hover && isFurther === this.isFurther) return;
    if (this.hover !== null) this.lastHover = this.hover;
    this.hover = index;
    if (index !== null) { this.lastHover = index; this.isFurther = isFurther; }
    if (!silent) this.#settle(Feel.key);
  }

  #updateHover() {
    const { touch, strip } = this, geometry = this.stripGeometry, { last, start } = touch;
    const isAway = Math.hypot(last[0] - start[0], last[1] - start[1]) > 16;
    touch.hasMoved ||= isAway;
    touch.wentOut ||= geometry.isOut(last);
    let under = this.grid ? null : this.#control(last);
    // The main button lies right below the items of Spaces and Tabs. Pulling down is the way back, not a visit there.
    if (under === 'main' && strip.control !== 'main' && touch.wentOut && geometry.flat) under = null;
    const own = strip.control === touch.control ? start : null;
    if ((!under || under === strip.control) && touch.hasMoved && geometry.isPulledBack(last, { start: own, wentOut: touch.wentOut, isBack: touch.isBack })) {
      if (touch.isBack) return;
      Object.assign(touch, { isBack: true, chose: true });
      this.over = null;
      this.isOpen = false;
      this.#setHover(null, false, true);
      return this.#settle(Feel.drop);
    }
    if (touch.hasMoved && under && (under !== strip.control || this.over && this.over !== under)) return this.#reach(under);
    this.over = null;
    if (touch.isBack) { touch.isBack = false; this.isOpen = true; this.#settle(Feel.drop); }
    if (isAway && this.#point(last)) touch.chose = true;
    this.#settle(Feel.key);
  }

  /** Another button in the same movement: its items take over the strip. */
  #reach(control) {
    if (this.over === control) return;
    Object.assign(this.touch, { chose: false, wentOut: false, isBack: false });
    this.#setHover(null, false, true);
    this.over = control;
    this.strip = { control, items: this.items(control), isSticky: false };
    this.lastHover = 0;
    this.fades = [];
    this.isOpen = true;
    this.#settle(Feel.drop);
  }

  #point(point) {
    const geometry = this.stripGeometry;
    if (this.hover !== null && this.isFurther && geometry.isFurther(point, true)) return true;
    const index = geometry.item(point, this.hover), item = this.strip.items[index];
    this.#setHover(index, !!item?.further && geometry.isFurther(point, false));
    return index !== null;
  }

  #pick(point) {
    if (this.stripGeometry.isPulledBack(point, { wentOut: true, isBack: this.hover === null })) this.#setHover(null);
    else this.#point(point);
  }

  #endStrip(touch) {
    const { over } = this;
    this.over = null;
    if (this.hover !== null) return this.#fire(this.hover, this.isFurther);
    if (over === 'tabs' && touch.control !== 'tabs') { this.closeStrip(); return this.tap('tabs'); }
    if (touch.chose) return this.closeStrip();
    this.strip.isSticky = true;
    this.#settle(Feel.drop);
  }

  #fire(index, isFurther) {
    const first = this.strip.items[index], item = isFurther && first.further || first, { x, y } = this.drops.key.frame;
    this.closeStrip();
    const point = [x, y];
    switch (item.action) {
      case 'reload': this.loading = 0; break;
      case 'share': this.say(this.words.shared); break;
      case 'copy': this.say(this.words.copied); break;
      case 'newTab': this.newTab(point); break;
      case 'more': this.openCard('more'); break;
      case 'close': this.closeTab(this.space.current, point); break;
      case 'closeAll': this.openCard('closeAll'); break;
      case 'tab': this.show(item.index, point); break;
      case 'space': this.#change(point, () => { this.at = item.index; }); break;
    }
  }

  // MARK: Pages

  /** Changes the page while a circle grows from the touch. */
  #change(point, change) {
    const old = this.tab, space = this.space;
    change();
    this.isHidden = false;
    this.reveal = this.tab === old ? null : { point, time: 0, tab: old, space };
    this.#settle(Feel.drop);
  }

  #finishReveal() {
    this.reveal = null;
  }

  show(index, point) {
    this.#change(point, () => { this.space.current = index; });
  }

  newTab(point) {
    if (this.space.tabs.length > 5) this.space.tabs.splice(this.space.current === 0 ? 1 : 0, 1);
    const isGrid = !!this.grid;
    this.grid = null;
    this.#change(point, () => { this.space.current = this.space.tabs.push(newTab(null)) - 1; });
    if (isGrid) this.reveal = { ...this.reveal, isGrid: true };
  }

  closeTab(index, point) {
    const { space } = this;
    this.#change(point, () => {
      space.tabs.splice(index, 1);
      if (!space.tabs.length) space.tabs.push(newTab(null));
      space.current = Math.min(space.current > index ? space.current - 1 : space.current, space.tabs.length - 1);
    });
  }

  scroll(to) {
    const { tab } = this, before = tab.scroll;
    tab.scroll = Math.min(Math.max(to, 0), Math.max(0, this.pageHeight(tab) - this.shape.height));
    this.run = Math.sign(tab.scroll - before) === Math.sign(this.run ?? 0) ? this.run + tab.scroll - before : tab.scroll - before;
    const isHidden = this.run > 26 ? true : this.run < -26 || tab.scroll === 0 ? false : this.isHidden;
    if (isHidden !== this.isHidden || this.touch) { this.isHidden = isHidden; this.#settle(Feel.drop); }
  }

  /** The view says how tall a page is. */
  pageHeight = () => this.shape.height;

  say(words) {
    this.toast = words;
    this.#settle(Feel.drop);
    this.#after(Feel.toast, () => { if (this.toast === words) { this.toast = null; this.#settle(Feel.drop); } });
  }

  // MARK: Swiping the main button to the next tab

  #sliding = false;

  #moveSlide(dx) {
    const { width } = this.shape, isPossible = dx < 0 || this.beside(-1);
    this.#slide.snap(isPossible ? Math.min(Math.max(dx * 1.7, -width), width) : dx * 0.22);
    const isArmed = !!isPossible && Math.abs(this.slide) > Math.min(width * 0.3, 130);
    if (isArmed !== !!this.isSlideArmed) { this.isSlideArmed = isArmed; this.#settle(Feel.drop); }
  }

  #endSlide({ velocity }) {
    const { width } = this.shape, isPossible = this.slide < 0 || this.beside(-1);
    const isFast = Math.abs(velocity[0]) > 420 && velocity[0] * this.slide > 0;
    const goes = isPossible && (this.isSlideArmed || isFast);
    this.isSlideArmed = !!goes;
    this.#slide.tune(...(this.calm?.on ? Feel.calm : Feel.page));
    this.#slide.target = goes ? Math.sign(this.slide) * (width + Feel.pageGap) : 0;
    this.#sliding = true;
    this.#settle(Feel.drop);
  }

  #finishSlide() {
    if (!this.#sliding && !this.slide) return;
    this.#sliding = false;
    if (Math.abs(this.#slide.target) >= this.shape.width) {
      const { space } = this, step = this.slide < 0 ? 1 : -1;
      if (this.beside(step)) space.current += step;
      else space.current = space.tabs.push(newTab(null)) - 1;
    }
    this.isSlideArmed = false;
    this.#slide.snap(0);
    this.#settle(Feel.drop);
  }

  // MARK: All tabs

  get #whole() {
    const { width, height } = this.shape;
    return rect(width / 2, height / 2, width, height, 0);
  }

  #place(frame, feel) {
    this.#held.to(frame, [0, 0, 0, 0], 1, this.calm?.on ? Feel.calm : feel);
  }

  #startLift() {
    this.touch.mode = 'lift';
    this.toast = null;
    this.grid = 'held';
    this.#held.forget();
    this.#place(this.#whole, Feel.page);
    this.#settle(Feel.drop);
    this.#moveLift(Feel.page);
  }

  #moveLift() {
    const { width, height } = this.shape, { start, last } = this.touch, travel = start[1] - last[1];
    const amount = Math.min(Math.max(travel / 320, 0), 1), follow = Math.min(Math.max(travel / 90, 0), 1), scale = 1 - 0.5 * amount;
    const bottom = height + (last[1] - 34 - height) * follow;
    this.#place(rect(width / 2 + (last[0] - start[0]) * 0.7 * follow, bottom - height * scale / 2, width * scale, height * scale, 30), Feel.follow);
  }

  #openCard() {
    this.grid = 'card';
    this.isHidden = false;
    this.#place(this.bar.gridCard(this.space.current), Feel.page);
    this.#settle(Feel.drop);
  }

  openGrid() {
    this.#held.forget();
    this.#place(this.#whole, Feel.page);
    this.#openCard();
  }

  closeGrid() {
    if (!this.grid) return;
    this.grid = 'closing';
    this.#place(this.#whole, Feel.page);
    this.#settle(Feel.drop);
  }

  #tapGrid(point) {
    const { space, bar } = this;
    for (let i = 0; i < space.tabs.length; i++) {
      const card = bar.gridCard(i);
      if (!inside(point, card)) continue;
      if (point[0] > card.x + card.w / 2 - 44 && point[1] < card.y - card.h / 2 + 44) {
        space.tabs.splice(i, 1);
        if (!space.tabs.length) { this.grid = null; space.tabs.push(newTab(null)); }
        space.current = Math.min(space.current > i ? space.current - 1 : space.current, space.tabs.length - 1);
        if (this.grid) this.#held.forget();
        if (this.grid) this.#place(bar.gridCard(space.current), Feel.page);
        return this.#settle(Feel.drop);
      }
      space.current = i;
      this.#held.forget();
      this.#place(card, Feel.page);
      return this.closeGrid();
    }
    this.closeGrid();
  }

  // MARK: Cards that grow out of the main button

  openCard(card) {
    this.card = card;
    this.toast = null;
    this.#settle(Feel.drop);
  }

  closeCard() {
    this.card = null;
    this.#settle(Feel.drop);
  }

  #tapCard(point) {
    const { card } = this, frame = this.bar.card(this.cardHeight), x = point[0] - frame.x + frame.w / 2, y = point[1] - frame.y + frame.h / 2;
    const isIn = inside(point, frame);
    if (isIn && card === 'search' && y > frame.h - 68) return;
    this.closeCard();
    if (!isIn) return;
    if (card === 'search') {
      const site = this.cardSites[Math.floor((y - 8) / 56)], index = this.space.tabs.findIndex(tab => tab.site === site);
      if (index >= 0) this.show(index, point);
      else if (site) this.#change(point, () => { this.space.tabs[this.space.current] = newTab(site); });
    } else if (card === 'closeAll') {
      if (y > 100 && x > frame.w / 2) this.#change(point, () => { this.space.tabs = [newTab(null)]; this.space.current = 0; });
    } else if (x < frame.w * 2 / 3 || y < frame.h * 3 / 4) {
      this.say(this.words.inApp);
    }
  }

  closeEverything() {
    this.touch = this.card = this.grid = this.toast = this.reveal = this.loading = this.over = this.hover = this.strip = null;
    this.isOpen = this.isHidden = this.isSlideArmed = this.#sliding = false;
    this.#timers = [];
    for (const spring of [this.#slide, this.#dim, this.#openness]) spring.snap(0);
  }
}

function newTab(site) {
  return { id: ++tabs, site, scroll: 0 };
}
