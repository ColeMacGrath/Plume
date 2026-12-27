import { Spring } from '../core/spring.js';

const SVG = 'http://www.w3.org/2000/svg';
/** How long a finger rests on the menu button before the list opens under it, in milliseconds. */
const HOLD = 160;

/**
 * Gives the page menu the movement of the app's strip: the chosen page leaves the bar as a drop that stays joined to
 * it. A pointer only has to move along. A finger holds, slides and lets go. The links stay ordinary links, so the
 * keyboard, VoiceOver and a page without scripts lose nothing.
 */
export class LiquidMenu {
  #base = new Spring(0, 0.16, 0.9, 0.05);
  #place = new Spring(0, 0.3, 0.74, 0.05);
  #open = new Spring(0, 0.34, 0.68, 0.002);
  #chosen = null;
  #finger = null;
  #hold = 0;
  #pressed = null;

  constructor(nav, { clock, calm }) {
    Object.assign(this, { nav, clock, calm });
    this.list = nav.querySelector('.pages');
    this.button = nav.querySelector('.menu');
    this.links = [...this.list.querySelectorAll('a')];
    this.list.classList.add('liquid');
    this.#build();
    clock.add(seconds => this.#step(seconds));
    this.#listen();
  }

  get #isColumn() { return this.list.matches(':popover-open'); }

  #build() {
    const make = (name, attributes, parent) => {
      const element = document.createElementNS(SVG, name);
      for (const [key, value] of Object.entries(attributes)) element.setAttribute(key, value);
      parent.append(element);
      return element;
    };
    this.drop = document.createElementNS(SVG, 'svg');
    this.drop.setAttribute('class', 'drop');
    this.drop.setAttribute('aria-hidden', 'true');
    const colors = make('linearGradient', { id: 'drop-rim', x2: 0, y2: 1 }, make('defs', {}, this.drop));
    make('stop', { 'stop-color': '#fff', 'stop-opacity': 0 }, colors);
    make('stop', { offset: 0.35, 'stop-color': '#fff', 'stop-opacity': 0.42 }, colors);
    make('stop', { offset: 1, 'stop-color': '#fff', 'stop-opacity': 0.16 }, colors);
    const glass = make('linearGradient', { id: 'drop-glass', x2: 0, y2: 1 }, this.drop.firstChild);
    make('stop', { 'stop-color': '#2f8b84' }, glass);
    make('stop', { offset: 0.5, 'stop-color': '#186a65' }, glass);
    this.shape = make('path', { class: 'shape', fill: 'url(#drop-glass)', stroke: 'url(#drop-rim)', 'stroke-width': 1 }, this.drop);
    this.face = make('g', {}, this.drop);
    this.icon = make('g', { class: 'icon', transform: 'translate(-12 -21)' }, this.face);
    this.word = make('text', { class: 'word', y: 19 }, this.face);
    this.nav.prepend(this.drop);
  }

  // MARK: Choosing

  /** Where a link stands, in the menu's own coordinates. `along` follows the bar, `edge` is where the drop leaves it. */
  #measure(link) {
    const nav = this.nav.getBoundingClientRect(), list = this.list.getBoundingClientRect(), box = link.getBoundingClientRect();
    return this.#isColumn
      ? { along: box.top + box.height / 2 - nav.top, edge: list.left - nav.left }
      : { along: box.left + box.width / 2 - nav.left, edge: list.bottom - nav.top };
  }

  #choose(link, pull = 0) {
    if (!link) return this.#close();
    const { along, edge } = this.#measure(link);
    this.edge = edge;
    this.isColumn = this.#isColumn;
    this.#base.target = along + pull * 0.05;
    this.#place.target = along + pull * 0.14;
    if (link !== this.#chosen) {
      this.#chosen?.classList.remove('chosen');
      link.classList.add('chosen');
      this.icon.replaceChildren(...[...link.querySelector('svg').children].map(part => part.cloneNode()));
      for (const name of ['fill', 'stroke', 'stroke-width', 'stroke-linecap', 'stroke-linejoin']) this.icon.setAttribute(name, link.querySelector('svg').getAttribute(name));
      this.word.textContent = link.textContent;
      // A drop that isn't out yet begins where the pointer is, and doesn't travel there.
      if (this.#open.value < 0.05 || this.calm.on) { this.#base.snap(this.#base.target); this.#place.snap(this.#place.target); }
      this.#chosen = link;
    }
    this.#open.target = 1;
    if (this.calm.on) this.#open.snap(1);
    this.clock.wake();
  }

  #close() {
    this.#chosen?.classList.remove('chosen');
    this.#chosen = null;
    this.#open.target = 0;
    if (this.calm.on) this.#open.snap(0);
    this.clock.wake();
  }

  /** The link at a place on the screen. A finger on the drop still means the link that the drop belongs to. */
  #at({ clientX: x, clientY: y }) {
    const list = this.list.getBoundingClientRect(), column = this.#isColumn, slack = 90;
    if (x < list.left - (column ? slack : 24) || x > list.right + 24 || y < list.top - 24 || y > list.bottom + (column ? 24 : slack)) return null;
    const away = link => { const box = link.getBoundingClientRect(); return column ? Math.abs(y - box.top - box.height / 2) : Math.max(box.left - x, x - box.right); };
    return this.links.reduce((near, link) => away(link) < away(near) ? link : near);
  }

  #follow(event) {
    const link = this.#at(event);
    if (!link) return this.#close();
    const box = link.getBoundingClientRect();
    this.#choose(link, this.#isColumn ? event.clientY - box.top - box.height / 2 : event.clientX - box.left - box.width / 2);
  }

  // MARK: Pointer, finger and keyboard

  #listen() {
    const { nav, list, button } = this;
    nav.addEventListener('pointermove', event => { if (event.pointerType === 'mouse' && !event.target.closest('.menu')) this.#follow(event); });
    nav.addEventListener('pointerleave', event => { if (event.pointerType === 'mouse') this.#close(); });
    this.shape.addEventListener('click', () => this.#chosen?.click());
    for (const link of this.links) {
      link.draggable = false;
      link.addEventListener('focus', () => { if (link.matches(':focus-visible')) this.#choose(link); });
      link.addEventListener('blur', () => this.#close());
    }
    list.addEventListener('toggle', event => { if (event.newState === 'closed') this.#close(); });

    // iOS would answer a resting finger with a text selection or a preview. From here on the finger is ours.
    for (const element of [list, button]) element.addEventListener('touchstart', event => event.preventDefault(), { passive: false });
    list.addEventListener('pointerdown', event => { if (event.pointerType !== 'mouse') this.#grab(event); });
    button.addEventListener('pointerdown', event => {
      if (event.pointerType === 'mouse') return;
      this.#pressed = event.pointerId;
      if (this.#isColumn) return;
      // A short tap stays a tap. Resting on the button opens the list right under the finger.
      this.#hold = setTimeout(() => { this.#hold = 0; this.isHeld = true; list.showPopover(); this.#grab(event); }, HOLD);
    });
    addEventListener('pointermove', event => { if (event.pointerId === this.#finger) this.#follow(event); });
    addEventListener('pointerup', event => {
      clearTimeout(this.#hold);
      const isPressed = event.pointerId === this.#pressed;
      this.#pressed = null;
      if (event.pointerId !== this.#finger) {
        if (isPressed) list.togglePopover();
        return;
      }
      const link = this.#at(event);
      this.#finger = null;
      if (link) return link.click();
      this.#close();
      // Letting go outside takes everything back. On the button itself the list stays, ready for a tap.
      if (this.isHeld && !button.contains(document.elementFromPoint(event.clientX, event.clientY))) list.hidePopover();
      this.isHeld = false;
    });
    addEventListener('pointercancel', event => {
      clearTimeout(this.#hold);
      this.#pressed = null;
      if (event.pointerId === this.#finger) { this.#finger = null; this.#close(); }
    });
    button.addEventListener('contextmenu', event => event.preventDefault());
    list.addEventListener('contextmenu', event => { if (this.#finger !== null) event.preventDefault(); });
  }

  #grab(event) {
    this.#finger = event.pointerId;
    this.#follow(event);
  }

  // MARK: Drawing

  #step(seconds) {
    const moving = [this.#base, this.#place, this.#open].map(spring => spring.step(seconds)).some(Boolean);
    const open = this.#open.value, isOut = open > 0.02;
    this.drop.classList.toggle('out', isOut);
    if (isOut) this.#draw(Math.max(0, open));
    return moving;
  }

  #draw(open) {
    const column = this.isColumn, [length, depth] = column ? [62, 92] : [94, 62];
    const half = length / 2 * (0.45 + 0.55 * open), out = depth * open, gap = 8 * open, r = Math.min(27, half, out / 2);
    const base = this.#base.value, key = this.#place.value, neck = (base + key) / 2, thin = half * 0.56;
    // Along the bar first, away from it second. A column turns both.
    const at = (along, away) => (column ? [this.edge - away, along] : [along, this.edge + away]).map(v => v.toFixed(2)).join(' ');
    const curve = (...points) => `C${points.map(point => at(...point)).join(' ')}`;
    const top = gap * 0.6, middle = (top + gap + r) / 2;
    // From the bar into the neck, over a round shoulder to the side, and around the far corner.
    const side = s => [
      [base + s * half * 0.8, -6], [base + s * half * 0.78, 1], [neck + s * thin, 0], [neck + s * thin, top],
      [neck + s * thin, middle], [key + s * half, middle - r * 0.45], [key + s * half, gap + r],
      [key + s * half, gap + out - r], [key + s * half, gap + out - r * 0.36], [key + s * (half - r * 0.36), gap + out], [key + s * (half - r), gap + out],
    ];
    const a = side(-1), b = side(1).reverse();
    this.shape.setAttribute('d', `M${at(...a[0])}${curve(a[1], a[2], a[3])}${curve(a[4], a[5], a[6])}L${at(...a[7])}${curve(a[8], a[9], a[10])}`
      + `L${at(...b[0])}${curve(b[1], b[2], b[3])}L${at(...b[4])}${curve(b[5], b[6], b[7])}${curve(b[8], b[9], b[10])}Z`);
    this.face.setAttribute('transform', `translate(${at(key, gap + out / 2)}) scale(${(0.5 + 0.5 * open).toFixed(3)})`);
    this.face.setAttribute('opacity', Math.min(1, Math.max(0, open * 1.6 - 0.5)).toFixed(3));
  }
}
