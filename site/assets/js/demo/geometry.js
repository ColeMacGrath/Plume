import { Feel } from './feel.js';

/** Sizes in points, measured on the devices of the simulator. A rail is the column of buttons beside the page. */
export const shapes = {
  phone: { name: 'phone', width: 402, height: 874, top: 62, bottom: 34, rail: false },
  duoClosed: { name: 'duoClosed', width: 466, height: 678, top: 0, bottom: 34, rail: true },
  duoOpen: { name: 'duoOpen', width: 951, height: 669, top: 0, bottom: 34, rail: true },
};

export const rect = (x, y, w, h, r = Math.min(w, h) / 2) => ({ x, y, w, h, r });
const clamp = (value, low, high) => Math.min(Math.max(value, low), Math.max(low, high));

/** Where the three buttons rest. All places are centers, as in BarGeometry.swift. */
export class BarGeometry {
  constructor(shape, wish) {
    Object.assign(this, shape);
    this.wish = wish;
    this.railWidth = this.rail ? 86 : 0;
    /** The address fills the lower edge of a narrow screen with a rail. */
    this.isFull = this.rail && Math.min(this.width, this.height) < 560;
  }

  get outward() {
    return this.rail ? [-1, 0] : [0, -1];
  }

  rest(control) {
    if (!this.rail) {
      const y = this.height - this.bottom - 26, middle = this.width / 2;
      if (control === 'spaces') return rect(48, y, 52, 52);
      if (control === 'tabs') return rect(this.width - 48, y, 52, 52);
      return rect(middle, y, clamp(this.wish, 88, this.width - 188), 52);
    }
    const y = this.height - this.bottom - 26, x = this.width - 43;
    if (control === 'tabs') return rect(x, y, 52, 52);
    if (control === 'spaces') return rect(x, y - 72, 52, 52);
    const left = 14, right = this.width - this.railWidth - 14;
    const width = this.isFull ? right - left : Math.min(Math.max(this.wish, 140), 300);
    return rect(right - width / 2, y, width, 52);
  }

  anchor(control) {
    const frame = this.rest(control);
    return this.rail && !(control === 'main' && this.isFull) ? [this.width - 43, frame.y] : [frame.x, frame.y];
  }

  /** The plus button of all tabs. */
  get plus() {
    const main = this.rest('main');
    return rect(this.rail && !this.isFull ? main.x + main.w / 2 - 28 : main.x, main.y, 56, 56);
  }

  pill(width) {
    return rect(this.rail ? this.rest('main').x : this.width / 2, this.height - Math.max(this.bottom - 7, 27), width, 30);
  }

  card(height) {
    const bottom = this.rail ? 18 : 20, main = this.rest('main');
    const width = Math.min(this.width - 26, 376);
    const x = this.rail ? clamp(main.x, 14 + width / 2, this.width - 14 - width / 2) : this.width / 2;
    return rect(x, this.height - bottom - height / 2, width, height, 34);
  }

  /** The cards of all tabs, two or four in a row, as in GridGeometry.swift. */
  gridCard(index) {
    const margin = this.width > 560 ? 32 : 18, gap = 16, right = this.width - (this.rail ? this.railWidth + 8 : margin);
    const room = right - margin, columns = (room - gap * 3) / 4 >= 150 ? 4 : 2;
    const width = (room - gap * (columns - 1)) / columns;
    const height = width * (this.width > this.height ? Math.min(0.84, Math.max(this.height / this.width, 0.6)) : 1.24);
    const top = Math.max(this.top, 16) + 56;
    return rect(margin + (index % columns) * (width + gap) + width / 2,
      top + Math.floor(index / columns) * (height + 44) + height / 2, width, height, 24);
  }
}

/** Where the items of a strip stand and which one a finger means, as in StripGeometry.swift. */
export class StripGeometry {
  constructor(count, control, bar) {
    this.bar = bar;
    this.control = control;
    const main = bar.rest('main');
    this.isAbove = control === 'main' && bar.isFull;
    this.outward = this.isAbove ? [0, -1] : bar.outward;
    this.anchor = bar.anchor(control);
    this.flat = this.outward[1] !== 0;
    this.step = count > 6 ? 48 : 56;
    const half = count * this.step / 2 + 5, distance = 86;
    let low = 12, high = (this.flat ? bar.width : bar.height) - 12;
    if (this.isAbove) { low = main.x - main.w / 2; high = main.x + main.w / 2; }
    if (!this.flat) high = main.y - main.h / 2 - 12;
    this.reach = !this.flat && control === 'main' ? Math.abs(this.anchor[0] - main.x) + main.w / 2 + 60 : 246;
    const along = clamp(this.anchor[this.flat ? 0 : 1], low + half, high - half);
    this.panel = this.flat
      ? rect(along, this.anchor[1] - distance, half * 2, 56, 28)
      : rect(this.anchor[0] + this.outward[0] * distance, along, 56, half * 2, 28);
    this.slots = Array.from({ length: count }, (_, i) => {
      const shift = (i - (count - 1) / 2) * this.step;
      return this.flat ? [along + shift, this.panel.y] : [this.panel.x, along + shift];
    });
  }

  travel([x, y]) {
    return (x - this.anchor[0]) * this.outward[0] + (y - this.anchor[1]) * this.outward[1];
  }

  isOut(point) {
    return this.travel(point) > 58;
  }

  isFurther(point, already) {
    return this.travel(point) > Feel.furtherStart - (already ? Feel.furtherSlack : 0);
  }

  isPulledBack(point, { start, wentOut, isBack }) {
    const line = wentOut ? Feel.backLine : Math.min(start ? this.travel(start) : 0, 0) - Feel.pullBack;
    return this.travel(point) < line + (isBack ? Feel.backSlack : 0);
  }

  item(point, current) {
    const out = this.travel(point);
    if (out <= -50 || out >= this.reach) return null;
    let best = null, distance = Feel.near;
    this.slots.forEach((slot, index) => {
      let gap = Math.abs(this.flat ? point[0] - slot[0] : point[1] - slot[1]);
      if (index === current) gap -= 5;
      if (gap < distance) { distance = gap; best = index; }
    });
    return best;
  }

  key(index, width, isFurther) {
    const [x, y] = this.slots[index], [ox, oy] = this.outward, height = 62;
    const lift = 28 + (ox ? width : height) / 2 + 1 + (isFurther ? Feel.furtherLift : 0);
    return rect(clamp(x + ox * lift, width / 2 + 8, this.bar.width - width / 2 - 8),
      Math.max(y + oy * lift, height / 2 + 8), width, height, 26);
  }
}
