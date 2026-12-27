import { Spring } from '../core/spring.js';

const parts = ['x', 'y', 'w', 'h', 'r'];

/** One glass shape whose place, size, color and visibility swing to where the stage wants them. */
export class Drop {
  #springs = Object.fromEntries(parts.map(part => [part, new Spring(0, 0.42, 0.72, 0.05)]));
  #tint = [0, 0, 0, 0].map(() => new Spring(0, 0.3, 1, 0.002));
  /** How visible its words and pictures are. */
  #ink = new Spring(1, 0.3, 1, 0.004);
  #isPlaced = false;

  to(frame, tint, ink, [response, damping]) {
    for (const part of parts) {
      this.#springs[part].tune(response, damping);
      this.#springs[part].target = frame[part];
    }
    this.#tint.forEach((spring, i) => { spring.target = tint[i]; });
    this.#ink.target = ink;
    if (!this.#isPlaced) this.snap();
  }

  snap() {
    this.#isPlaced = true;
    for (const spring of [...Object.values(this.#springs), ...this.#tint, this.#ink]) spring.snap(spring.target);
  }

  /** The next target is taken at once. */
  forget() {
    this.#isPlaced = false;
  }

  step(seconds) {
    let moving = false;
    for (const spring of [...Object.values(this.#springs), ...this.#tint, this.#ink]) moving = spring.step(seconds) || moving;
    return moving;
  }

  get frame() {
    const s = this.#springs;
    return { x: s.x.value, y: s.y.value, w: Math.max(0, s.w.value), h: Math.max(0, s.h.value), r: s.r.value, tint: this.#tint.map(t => t.value) };
  }

  get ink() {
    return this.#ink.value;
  }
}
