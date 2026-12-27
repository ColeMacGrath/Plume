import { Spring } from '../core/spring.js';
import { sceneAt } from './scene.js';

/** How long the clouds keep drifting after the last touch, in seconds. Then the page rests and uses no power. */
const DRIFT = 14;

/** Carries the light through the day. It knows where the reader is and tells the renderer what to draw. */
export class Journey {
  #day = new Spring(0, 0.42, 1);
  #lean = [new Spring(0, 1.1, 0.8), new Spring(0, 1.1, 0.8)];
  /** Ocean, violet and ember. Each follows the pointer and the scroll at its own pace, and swings back by itself. */
  #strands = [[0.13, 1.7, 0.42], [-0.1, 1.15, 0.36], [0.07, 0.8, 0.3]].map(([pull, response, damping]) =>
    Object.assign(new Spring(0, response, damping), { pull }));
  #time = 40;
  /** 0 to 1 in the first seconds. The live feather starts exactly as the picture it replaces, then comes loose. */
  #loose = 0;
  #left = DRIFT;
  #stale = true;
  #skips = false;
  #place = 0;

  constructor({ moments, renderer, clock, calm, dark }) {
    Object.assign(this, { moments, renderer, clock, calm, dark });
    clock.add((seconds) => this.#step(seconds));
    renderer.onready = () => this.refresh();
    for (const preference of [calm, dark]) preference.changed(() => this.refresh());
    dark.changed(() => this.#color());
    addEventListener('resize', () => this.refresh());
    document.addEventListener('visibilitychange', () => this.refresh());
  }

  /** Moves to a place in the day. With `at once` the light is simply there. */
  go(day, { atOnce = false } = {}) {
    // Someone who prefers less motion sees each moment whole, never the way between two.
    if (this.calm.on) this.#day.snap(Math.round(day));
    else if (atOnce) this.#day.snap(day);
    else {
      // The way down stirs the strands, like air.
      const wind = Math.max(-0.5, Math.min(0.5, day - this.#day.target));
      for (const strand of this.#strands) strand.speed -= wind * strand.pull * 28;
      this.#day.target = day;
    }
    this.#place = Math.round(day);
    this.#color();
    this.refresh();
  }

  /** The page itself gets the color of the sky. Browsers show it around their own bars. */
  #color() {
    const moment = this.moments[this.#place], isEnd = this.#place > 0 && this.#place === this.moments.length - 1;
    // Words over the night are light for everyone, in the header too.
    document.documentElement.style.colorScheme = moment.isNight ? 'dark' : '';
    document.documentElement.style.backgroundColor = (this.dark.on ? moment.dark : moment.light).sky[isEnd ? 2 : 0];
  }

  /** The pointer pulls the glass a little. Both values go from -1 to 1. */
  lean(x, y) {
    if (this.calm.on) return;
    this.#lean[0].target = x;
    this.#lean[1].target = y;
    for (const strand of this.#strands) strand.target = (x + y * 0.35) * strand.pull;
    this.refresh();
  }

  refresh() {
    this.#left = DRIFT;
    this.#stale = true;
    this.clock.wake();
  }

  /** A feather in the air is never quite still. On its tile it is. It also turns a little between two moments. */
  #float(feather, tile) {
    const t = this.#time, loose = (1 - tile) * this.#loose, way = Math.sin(Math.PI * (this.#day.value % 1));
    feather[1] += (Math.sin(t * 0.7) * 0.007 - way * 0.04) * loose;
    feather[3] += (Math.sin(t * 0.45 + 1) * 0.022 + way * 0.3) * loose + this.#lean[0].value * 0.02;
  }

  /** How far each strand stands from its place. They breathe at different speeds, so no two moments look the same. */
  #sway(fan, tile) {
    if (this.calm.on) return fan;
    const t = this.#time, loose = (1 - tile * 0.94) * this.#loose;
    return fan.map((angle, i) => {
      const breath = Math.sin(t * [0.61, 0.83, 0.47][i] + i * 2.1) * [0.055, 0.05, 0.032][i] + Math.sin(t * [1.37, 1.13, 1.61][i] + i) * 0.012;
      return angle * this.#loose + (breath + Math.max(-0.3, Math.min(0.3, this.#strands[i].value))) * loose;
    });
  }

  #step(seconds) {
    const calm = this.calm.on;
    // Something else on the page may keep the clock running. A light at rest stays as it is.
    if (!this.#stale && (calm || this.#left <= 0)) return false;
    const isStale = this.#stale;
    this.#stale = false;
    const moving = this.#day.step(seconds) | this.#lean[0].step(seconds) | this.#lean[1].step(seconds)
      | this.#strands.reduce((any, strand) => strand.step(seconds) || any, false);
    this.#left -= seconds;
    // The drift slows down before it stops, so nobody sees it end.
    if (!calm) this.#time += seconds * Math.min(1, Math.max(0, this.#left / 4));
    // Clouds are slow. Every second frame is enough for them, and leaves room for what a visitor touches.
    this.#skips = !this.#skips && !moving && !isStale;
    if (this.#skips) return this.#left > 0;
    this.#loose = Math.min(1, this.#loose + seconds / 2.5);
    const tall = innerWidth < innerHeight * 0.95;
    const scene = sceneAt(this.moments, this.#day.value, { dark: this.dark.on, tall });
    if (!calm) this.#float(scene.feather, scene.glass[2]);
    this.renderer.draw(scene, { time: this.#time, lean: calm ? [0, 0] : this.#lean.map(l => l.value), strands: this.#sway(scene.fan, scene.glass[2]), seconds });
    return !calm && (moving || this.#left > 0);
  }
}
