import { drawGrid, drawSite, drawStart, sites, tabIcon } from './pages.js';
import { symbol } from './symbols.js';

const sans = 'system-ui, -apple-system, "Segoe UI", sans-serif', round = 'ui-rounded, "SF Pro Rounded", system-ui, sans-serif';
const more = [['pin', 'pin'], ['split', 'split'], ['find', 'find'], ['size', 'size'], ['download', 'downloads'], ['history', 'history'], ['book', 'bookmarks'], ['print', 'print'], ['slider', 'site'], ['spaces', 'spaces'], ['gear', 'settings']];

/** Draws the stage: pages and glass with one renderer, words and symbols on a second canvas above it. */
export class Screen {
  #ink;
  #scale = 1;
  #pictures = new Map();
  #grid = null;
  #scales = new Map();

  constructor({ glass, inkCanvas, words }) {
    this.glass = glass;
    this.inkCanvas = inkCanvas;
    this.words = words;
    this.#ink = inkCanvas.getContext('2d');
  }

  /** The width of words on the main button, in points. */
  measure = text => {
    this.#ink.font = `600 15px ${sans}`;
    return this.#ink.measureText(text).width;
  };

  /** `scale` is the number of pixels for one point. */
  resize(shape, scale) {
    const before = this.#scales.get(shape.name);
    if (this.shape === shape && before === scale) return;
    // An iPhone Duo keeps the pictures of both screens. A new size of the window needs new ones.
    if (before && Math.abs(scale - before) > 0.01) this.forget();
    this.#scales.set(shape.name, scale);
    this.shape = shape;
    this.#scale = scale;
    for (const canvas of [this.glass.canvas, this.inkCanvas]) {
      canvas.width = Math.round(shape.width * scale);
      canvas.height = Math.round(shape.height * scale);
    }
  }

  /** Drops all pictures, for example after a change of size or appearance. */
  forget() {
    this.#pictures.clear();
    this.#grid = null;
    this.glass.forget();
  }

  #key(stage, tab, space) {
    return `${stage.shape.name} ${tab.site ?? `${space.name} ${stage.isDark}`}`;
  }

  /** The picture of a tab. Pictures are made once and kept. */
  picture(stage, tab, space = stage.space) {
    const key = this.#key(stage, tab, space);
    if (!this.#pictures.has(key)) {
      const sharp = Math.min(this.#scale, 2);
      this.#pictures.set(key, tab.site ? drawSite(tab.site, stage.bar, sharp) : drawStart(space, stage.bar, sharp, stage.isDark, this.words));
    }
    return this.#pictures.get(key);
  }

  /** Makes the next missing picture while nothing moves, so no gesture has to wait. Returns false when all are there. */
  prepareOne(stage) {
    for (const space of stage.spaces) {
      for (const tab of [...space.tabs, { site: null }]) {
        if (this.#pictures.has(this.#key(stage, tab, space))) continue;
        this.glass.prepare(this.picture(stage, tab, space));
        return true;
      }
    }
    return false;
  }

  #gridPicture(stage) {
    const key = [stage.shape.name, stage.space.name, stage.isDark, stage.space.current, ...stage.space.tabs.map(tab => tab.id)].join();
    if (this.#grid?.key !== key) {
      if (this.#grid) this.glass.forget(this.#grid);
      this.#grid = { key, ...drawGrid(stage.space, stage.space.tabs, stage.bar, Math.min(this.#scale, 2), stage.isDark, tab => this.picture(stage, tab)) };
    }
    return this.#grid;
  }

  draw(stage) {
    const { width, height } = this.shape, { tab, reveal, drops } = stage;
    const scene = { width, height, dim: stage.dim, dark: stage.isDark, join: stage.strip ? 20 : 8, finger: stage.finger, scroll: [tab.scroll, 0] };
    scene.first = this.picture(stage, tab);
    if (reveal) {
      const far = Math.max(...[0, width].flatMap(x => [0, height].map(y => Math.hypot(x - reveal.point[0], y - reveal.point[1]))));
      const t = reveal.time, eased = t * t * (3 - 2 * t) * 0.35 + t ** 2.2 * 0.65;
      scene.second = scene.first;
      scene.first = reveal.isGrid ? this.#grid ?? scene.first : this.picture(stage, reveal.tab, reveal.space);
      Object.assign(scene, { mode: 2, move: [...reveal.point, eased * (far + 30), 0], scroll: [reveal.isGrid ? 0 : reveal.tab.scroll, tab.scroll] });
    } else if (stage.slide) {
      const next = stage.slideTarget;
      scene.second = this.picture(stage, next ?? { site: null });
      Object.assign(scene, { mode: 1, move: [stage.slide, 0, 0, 0], scroll: [tab.scroll, next?.scroll ?? 0] });
    } else if (stage.grid) {
      const { x, y, w, h, r } = stage.held;
      scene.second = scene.first;
      scene.first = this.#gridPicture(stage);
      Object.assign(scene, { mode: 3, move: [x, y, w, h], corner: [r, stage.grid === 'held' ? 0.45 : 0], scroll: [0, tab.scroll] });
    }
    scene.shapes = [drops.spaces, drops.tabs, drops.main].map(drop => drop.frame);
    if (stage.strip) scene.shapes.push(drops.panel.frame, drops.key.frame);
    this.glass.draw(scene);
    this.#drawInk(stage);
  }

  // MARK: Words and symbols

  #drawInk(stage) {
    const c = this.#ink, { width, height } = this.shape, scale = this.inkCanvas.width / width;
    c.setTransform(scale, 0, 0, scale, 0, 0);
    c.clearRect(0, 0, width, height);
    const dark = stage.isDark, ink = dark ? '#fff' : '#0a1213';
    this.#status(stage);
    if (stage.grid === 'card') this.#gridButtons(stage);
    c.textBaseline = 'middle';
    const { drops, space } = stage;

    this.#on(drops.spaces, ink, ({ x, y }) => {
      if (space.symbol) return symbol(c, space.symbol, x, y, 25, 1.8);
      this.#text(space.letter, x, y + 0.5, `600 20px ${round}`);
    });
    this.#on(drops.tabs, ink, ({ x, y }) => {
      if (stage.grid && stage.grid !== 'held') return symbol(c, 'check', x, y, 21, 2.4);
      c.lineWidth = 2;
      c.beginPath(); c.roundRect(x - 10.5, y - 10.5, 21, 21, 6); c.stroke();
      this.#text(String(space.tabs.length), x, y + 0.5, `700 13px ${sans}`);
    });
    this.#main(stage, ink);
    if (stage.strip) this.#strip(stage, ink);
    c.textBaseline = 'alphabetic';
  }

  #text(text, x, y, font, align = 'center') {
    const c = this.#ink;
    c.font = font;
    c.textAlign = align;
    c.fillText(text, x, y);
  }

  /** Draws on a drop and fades with it. */
  #on(drop, color, draw) {
    if (drop.ink < 0.02) return;
    const c = this.#ink;
    c.save();
    c.globalAlpha = Math.min(1, drop.ink);
    c.fillStyle = c.strokeStyle = color;
    draw(drop.frame);
    c.restore();
  }

  #main(stage, ink) {
    const c = this.#ink, { frame } = stage.drops.main, { label } = stage;
    c.save();
    c.fillStyle = c.strokeStyle = ink;
    c.beginPath(); c.roundRect(frame.x - frame.w / 2, frame.y - frame.h / 2, frame.w, frame.h, Math.min(frame.r, frame.w / 2, frame.h / 2)); c.clip();
    if (stage.card) {
      const share = Math.min(1, frame.h / stage.cardHeight);
      c.globalAlpha = Math.max(0, share * 1.6 - 0.6);
      c.translate(frame.x, frame.y);
      c.scale(0.9 + 0.1 * share, 0.9 + 0.1 * share);
      this.#card(stage, stage.bar.card(stage.cardHeight), ink);
    } else if (stage.isPlus) {
      symbol(c, 'plus', frame.x, frame.y, 24, 2.3);
    } else if (frame.h < 90) {
      // On the way to the small address the symbol goes and the words shrink.
      const small = Math.min(1, Math.max(0, (46 - frame.h) / 14)), size = 15 - 2 * small, words = this.measure(label.text) * size / 15, room = 27 * (1 - small);
      const left = frame.x - (words + room) / 2;
      c.save();
      c.globalAlpha = 1 - small;
      symbol(c, label.symbol, left + 9, frame.y, 19, 1.9);
      c.restore();
      this.#text(label.text, left + room, frame.y + 0.5, `600 ${size}px ${sans}`, 'left');
    }
    c.restore();
    if (stage.loading !== null && !stage.card) this.#rim(stage, frame);
  }

  /** The light that runs around the main button while a page loads. */
  #rim({ loading, space }, { x, y, w, h }) {
    const c = this.#ink, r = h / 2, around = 2 * (w - h) + Math.PI * h, done = Math.min(1, Math.max(0.06, loading));
    c.save();
    c.globalAlpha = Math.min(1, Math.max(0, (1.06 - loading) * 9));
    c.strokeStyle = `rgb(${space.color.map(v => Math.round((v + (1 - v) * 0.15) * 255)).join(' ')})`;
    c.lineWidth = 2.5;
    c.lineCap = 'round';
    c.setLineDash([around * done, around]);
    c.beginPath();
    c.moveTo(x, y - r); c.lineTo(x + w / 2 - r, y - r);
    c.arc(x + w / 2 - r, y, r, -Math.PI / 2, Math.PI / 2);
    c.lineTo(x - w / 2 + r, y + r);
    c.arc(x - w / 2 + r, y, r, Math.PI / 2, Math.PI * 1.5);
    c.closePath(); c.stroke();
    c.restore();
  }

  #icon(item, x, y, isKey, ink) {
    const c = this.#ink;
    if (item.tab) return tabIcon(c, item.tab, x, y + (isKey ? 0 : 0), 26);
    if (item.space && !item.space.symbol) {
      c.save();
      c.fillStyle = `rgb(${item.space.color.map(v => Math.round(v * 255)).join(' ')})`;
      c.beginPath(); c.roundRect(x - 13, y - 13, 26, 26, 7.3); c.fill();
      c.fillStyle = '#fff';
      this.#text(item.space.letter, x, y + 0.5, `700 14px ${round}`);
      c.restore();
      return;
    }
    c.strokeStyle = c.fillStyle = item.isRed && !isKey ? '#ff383c' : isKey ? '#fff' : ink;
    symbol(c, item.symbol, x, y, 23, 2);
  }

  #strip(stage, ink) {
    const c = this.#ink, { strip, openness } = stage, geometry = stage.stripGeometry, { frame } = stage.drops.panel;
    const chevron = geometry.flat ? 'up' : 'side', [ox, oy] = geometry.outward;
    c.save();
    c.beginPath(); c.roundRect(frame.x - frame.w / 2, frame.y - frame.h / 2, frame.w, frame.h, Math.min(28, frame.w / 2, frame.h / 2)); c.clip();
    const size = 0.4 + 0.6 * Math.min(1, openness);
    strip.items.forEach((item, i) => {
      const alpha = (stage.fades[i] ?? 1) * Math.min(1, Math.max(0, openness * 1.3 - 0.3));
      if (alpha < 0.02) return;
      const [sx, sy] = geometry.slots[i];
      c.save();
      c.globalAlpha = alpha;
      c.translate(frame.x + (sx - geometry.panel.x) * openness, frame.y + (sy - geometry.panel.y) * openness);
      c.scale(size, size);
      this.#icon(item, 0, 0, false, ink);
      if (item.further) { c.strokeStyle = ink; symbol(c, chevron, ox * 21, oy * 21, 20, 2); }
      c.restore();
    });
    c.restore();
    const key = stage.drops.key, index = stage.hover ?? stage.lastHover ?? 0, first = strip.items[index];
    if (!first) return;
    const item = stage.isFurther && first.further || first;
    this.#on(key, '#fff', ({ x, y, w, h }) => {
      c.translate(x, y);
      const share = Math.min(1, h / 62);
      c.scale(share, share);
      this.#icon(item, 0, -9, true, ink);
      c.fillStyle = '#fff';
      this.#text(item.title, 0, 15, `600 12px ${sans}`);
      if (first.further && item === first) { c.globalAlpha *= 0.7; symbol(c, chevron, ox * (w / 2 / share - 7), oy * 25, 18, 2); }
    });
  }

  #card(stage, { w, h }, ink) {
    const c = this.#ink, dark = stage.isDark, quiet = dark ? 'rgb(235 235 245 / .6)' : 'rgb(60 60 67 / .62)';
    if (stage.card === 'more') {
      more.forEach(([name, word], i) => {
        const x = (i % 3 - 1) * 117.3, y = -h / 2 + 42 + Math.floor(i / 3) * 86;
        symbol(c, name, x, y, 25, 1.7);
        this.#text(this.words.moreItems[word], x, y + 30, `400 13px ${sans}`);
      });
    } else if (stage.card === 'closeAll') {
      this.#text(this.words.closeAllQuestion, 0, -h / 2 + 38, `600 17px ${sans}`);
      c.fillStyle = quiet;
      this.#text(this.words.pinsStay, 0, -h / 2 + 64, `400 15px ${sans}`);
      [[this.words.cancel, -1, dark ? '#ffffff24' : '#0000001a', ink], [this.words.closeAll, 1, '#ff383c', '#fff']].forEach(([word, side, fill, color]) => {
        c.fillStyle = fill;
        c.beginPath(); c.roundRect(side * w / 4 - (w / 4 - 15), h / 2 - 66, w / 2 - 30, 48, 24); c.fill();
        c.fillStyle = color;
        this.#text(word, side * w / 4, h / 2 - 41.5, `600 16px ${sans}`);
      });
    } else {
      stage.cardSites.forEach((id, i) => {
        const y = -h / 2 + 8 + 28 + i * 56, site = sites[id];
        tabIcon(c, { site: id }, -w / 2 + 38, y, 30);
        c.fillStyle = ink;
        this.#text(site.title, -w / 2 + 66, y - 9, `500 16px ${sans}`, 'left');
        c.fillStyle = quiet;
        this.#text(site.host, -w / 2 + 66, y + 11, `400 13px ${sans}`, 'left');
      });
      c.fillStyle = dark ? '#ffffff24' : '#00000014';
      c.beginPath(); c.roundRect(-w / 2 + 10, h / 2 - 58, w - 20, 48, 24); c.fill();
      c.strokeStyle = c.fillStyle = quiet;
      symbol(c, 'search', -w / 2 + 37, h / 2 - 34, 19, 1.9);
      this.#text(this.words.searchField, -w / 2 + 58, h / 2 - 33.5, `400 17px ${sans}`, 'left');
    }
  }

  #gridButtons(stage) {
    const c = this.#ink, { space, bar } = stage, dark = stage.isDark;
    space.tabs.forEach((_, i) => {
      const card = bar.gridCard(i), x = card.x + card.w / 2 - 22, y = card.y - card.h / 2 + 22;
      c.fillStyle = dark ? 'rgb(32 56 58 / .92)' : 'rgb(218 231 229 / .92)';
      c.beginPath(); c.arc(x, y, 15, 0, 7); c.fill();
      c.strokeStyle = dark ? '#fff' : '#0a1213';
      symbol(c, 'close', x, y, 14, 2);
      if (i !== space.current) return;
      const { held } = stage;
      c.strokeStyle = `rgb(${space.color.map(v => Math.round((dark ? v + (1 - v) * 0.12 : v) * 255)).join(' ')})`;
      c.lineWidth = 3;
      c.beginPath(); c.roundRect(held.x - held.w / 2, held.y - held.h / 2, held.w, held.h, held.r); c.stroke();
    });
  }

  /** Time, signal and battery, where each device has them. */
  #status(stage) {
    // While a page opens, the old one is still under the clock for most of the time.
    const isOld = stage.reveal && !stage.reveal.isGrid && stage.reveal.time < 0.75;
    const c = this.#ink, { shape } = this, site = sites[(isOld ? stage.reveal.tab : stage.tab).site];
    const light = stage.grid && stage.grid !== 'closing' ? stage.isDark : site ? site.dark : stage.isDark;
    c.textBaseline = 'middle';
    c.fillStyle = c.strokeStyle = light ? '#fff' : '#000';
    c.globalAlpha = 1 - stage.dim;
    if (!shape.rail) {
      this.#text('9:41', 73, 33, `600 17px ${sans}`);
      [5, 7, 9.5, 12].forEach((h, i) => { c.beginPath(); c.roundRect(288 + i * 5, 39 - h, 3.2, h, 1); c.fill(); });
      this.#wifi(321, 38.500, 1);
      c.beginPath(); c.roundRect(339, 26.5, 25, 13, 4.2); c.fill();
      c.beginPath(); c.roundRect(365.2, 30.7, 1.6, 4.6, 1); c.fill();
      c.fillStyle = '#000'; c.globalAlpha = 1;
      c.beginPath(); c.roundRect(138.500, 14, 125, 37, 18.5); c.fill();
    } else {
      const isOpen = shape.name === 'duoOpen', x = shape.width - (isOpen ? 48 : 48), y = isOpen ? 40 : 93;
      this.#text('9:41', x, y, `600 ${isOpen ? 16 : 16.5}px ${sans}`);
      c.lineWidth = 3; c.lineCap = 'round';
      c.beginPath(); c.arc(x, y + 38, 19, Math.PI * 0.86, Math.PI * 2.14); c.stroke();
      this.#wifi(x, y + 44, 1);
      [-10, -3.5, 3.5, 10].forEach((dx, i) => { c.beginPath(); c.arc(x + dx, y + (i % 3 ? 57.5 : 54.5), 1.9, 0, 7); c.fill(); });
      if (!isOpen) { c.fillStyle = '#000'; c.globalAlpha = 1; c.beginPath(); c.arc(x, 48, 18.5, 0, 7); c.fill(); }
    }
    c.globalAlpha = 1;
    c.textBaseline = 'alphabetic';
  }

  #wifi(x, y, size) {
    const c = this.#ink;
    c.save();
    c.lineCap = 'butt';
    c.lineWidth = 2.5 * size;
    for (const r of [6.2, 10.2]) { c.beginPath(); c.arc(x, y, r * size, -Math.PI * 0.75, -Math.PI * 0.25); c.stroke(); }
    c.beginPath(); c.moveTo(x, y); c.arc(x, y, 3.4 * size, -Math.PI * 0.75, -Math.PI * 0.25); c.closePath(); c.fill();
    c.restore();
  }
}
