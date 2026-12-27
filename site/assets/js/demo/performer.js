import { scenes } from './scenes.js';

const flick = t => 1 - (1 - t) ** 3;
const ease = t => t < 0.5 ? 4 * t ** 3 : 1 - (2 - 2 * t) ** 3 / 2;

/** Plays scenes on a stage with a ghost finger. It uses the same `down`, `move` and `up` as a visitor. */
export class Performer {
  #queue = [];
  #steps = null;
  #step = 0;
  #time = 0;
  #from = [0, 0];
  #point = [0, 0];
  #isDown = false;

  /** `finger` is the element that shows where the ghost touches. */
  constructor(stage, finger) {
    this.stage = stage;
    this.finger = finger;
  }

  /** Called with the name of each scene that begins, and with null at the end. */
  onscene = null;

  get isPlaying() {
    return !!this.#steps;
  }

  /** Plays scenes one after the other. */
  play(names) {
    this.stop();
    this.#queue = [...names];
    this.#next();
  }

  /** Ends at once and leaves the stage to the visitor. */
  stop() {
    if (!this.#steps) return;
    this.#steps = null;
    this.#queue = [];
    if (this.#isDown) this.stage.cancel();
    this.#show(false);
    this.onscene?.(null);
  }

  #next() {
    const name = this.#queue.shift();
    this.#steps = name ? scenes[name] : null;
    this.#step = this.#time = 0;
    this.#isDown = false;
    this.onscene?.(name ?? null);
    if (name) this.#begin();
    else this.#show(false);
  }

  #find(place) {
    if (typeof place === 'function') return place(this.stage);
    if (typeof place === 'number') {
      const slots = this.stage.stripGeometry?.slots ?? [];
      return slots[Math.min(place, slots.length - 1)] ?? this.#point;
    }
    const { x, y } = this.stage.bar.rest(place);
    return [x, y];
  }

  /** What a step does at its start. */
  #begin() {
    const [kind, value] = this.#steps[this.#step];
    this.#time = 0;
    if (kind === 'do') value(this.stage);
    if (kind === 'down') {
      this.#point = this.#find(value);
      this.#isDown = true;
      this.stage.down(this.#point);
      this.#show(true);
    }
    if (kind === 'up') {
      this.#isDown = false;
      this.stage.up();
      this.#show(false);
    }
    if (kind === 'glide' || kind === 'flick') { this.#from = this.#point; this.#point = [...this.#from]; }
  }

  step(seconds) {
    if (!this.#steps) return false;
    this.#time += seconds;
    const [kind, value, length = 0] = this.#steps[this.#step];
    if (kind === 'glide' || kind === 'flick') {
      const to = this.#find(value), share = (kind === 'flick' ? flick : ease)(Math.min(1, this.#time / length));
      this.#point = this.#from.map((v, i) => v + (to[i] - v) * share);
      this.stage.move(this.#point, seconds);
    }
    this.#place();
    if (this.#time >= (kind === 'wait' ? value : length)) {
      this.#step += 1;
      if (this.#step < this.#steps.length) this.#begin(); else this.#next();
    }
    return true;
  }

  #show(isVisible) {
    this.#place();
    this.finger.classList.toggle('pressing', isVisible);
  }

  #place() {
    const { width, height } = this.stage.shape;
    this.finger.style.left = `${this.#point[0] / width * 100}%`;
    this.finger.style.top = `${this.#point[1] / height * 100}%`;
  }
}
