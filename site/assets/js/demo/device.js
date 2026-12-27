import { Glass } from './glass.js';
import { Screen } from './screen.js';
import { Stage } from './stage.js';

/** A live device on the page. It joins the stage, the screen and the visitor's finger. */
export class Device {
  #wasBusy = true;
  #isSeen = false;
  #pointer = null;

  /** Returns null where the browser can't draw the glass. The picture in the page stays then. */
  static create(element, options) {
    const glass = Glass.create(element.querySelector('.glass-layer'));
    return glass && new Device(element, glass, options);
  }

  constructor(element, glass, { shape, words, clock, calm, dark }) {
    Object.assign(this, { element, clock, dark });
    this.inkCanvas = element.querySelector('.ink-layer');
    this.screen = new Screen({ glass, inkCanvas: this.inkCanvas, words });
    this.stage = new Stage(shape, { words, measure: this.screen.measure, calm });
    this.stage.prefersDark = dark.on;
    this.stage.pageHeight = tab => this.screen.picture(this.stage, tab).height;
    glass.onready = () => { this.screen.forget(); this.wake(); };
    dark.changed(() => { this.stage.prefersDark = dark.on; this.screen.forget(); this.setShape(this.stage.shape); });
    clock.add(seconds => this.#step(seconds));
    new ResizeObserver(() => this.#measure()).observe(this.inkCanvas);
    new IntersectionObserver(([entry]) => {
      this.#isSeen = entry.isIntersecting;
      this.wake();
      this.onseen?.(entry.intersectionRatio > 0.6);
    }, { threshold: [0, 0.6, 0.7] }).observe(element);
    this.#listen();
  }

  /** Called with true when the device is well in view, and with false when it leaves. */
  onseen = null;
  /** Called when a visitor touches the screen. */
  ontouch = null;
  /** Extra work for each frame, such as a scene. Returns true while it isn't finished. */
  onframe = null;

  /** Draws once before anyone looks, so the first look costs nothing while the page scrolls. */
  warm() {
    if (this.#isSeen || !this.screen.shape) return;
    this.screen.draw(this.stage);
    this.element.classList.add('live');
  }

  wake() {
    this.#wasBusy = true;
    this.clock.wake();
  }

  setShape(shape) {
    this.stage.setShape(shape);
    this.#measure();
  }

  #measure() {
    const { shape } = this.stage, { width } = this.inkCanvas.getBoundingClientRect();
    if (!width) return;
    // Plain displays also get twice the sharpness, because small words and thin glass edges need it.
    this.screen.resize(shape, Math.min(3, width / shape.width * Math.min(Math.max(devicePixelRatio, 2), 2.5)));
    this.wake();
  }

  #step(seconds) {
    if (!this.#isSeen || !this.screen.shape) return false;
    const plays = this.onframe?.(seconds), moves = this.stage.step(seconds);
    // One more frame after the last movement, so the final state is on screen.
    if (plays || moves || this.#wasBusy) this.screen.draw(this.stage);
    this.element.classList.add('live');
    this.#wasBusy = !!(plays || moves);
    if (this.#wasBusy) return true;
    if (this.screen.prepareOne(this.stage)) return true;
    return false;
  }

  /** Draws the current state now. */
  draw() {
    this.screen.draw(this.stage);
  }

  // MARK: The visitor

  #point(event) {
    const box = this.inkCanvas.getBoundingClientRect();
    const scale = this.stage.shape.width / box.width;
    return [(event.clientX - box.left) * scale, (event.clientY - box.top) * scale];
  }

  #listen() {
    const canvas = this.inkCanvas, { stage } = this;
    let time = 0;
    // A finger on Plume's own controls belongs to Plume. Anywhere else it scrolls the website around the device.
    canvas.addEventListener('touchstart', event => {
      if (event.touches.length === 1 && stage.isGesture(this.#point(event.changedTouches[0]))) event.preventDefault();
    }, { passive: false });
    canvas.addEventListener('pointerdown', event => {
      if (event.button || this.#pointer !== null) return;
      const point = this.#point(event);
      this.ontouch?.();
      if (event.pointerType === 'touch' && !stage.isOwn(point)) return;
      this.#pointer = event.pointerId;
      canvas.setPointerCapture(event.pointerId);
      time = event.timeStamp;
      stage.down(point);
      this.wake();
    });
    canvas.addEventListener('pointermove', event => {
      if (event.pointerId !== this.#pointer) {
        if (event.pointerType === 'mouse') canvas.classList.toggle('own', stage.isOwn(this.#point(event)));
        return;
      }
      stage.move(this.#point(event), (event.timeStamp - time) / 1000);
      time = event.timeStamp;
      this.wake();
    });
    const end = isLost => event => {
      if (event.pointerId !== this.#pointer) return;
      this.#pointer = null;
      if (isLost) stage.cancel(); else stage.up();
      this.wake();
    };
    canvas.addEventListener('pointerup', end(false));
    canvas.addEventListener('pointercancel', end(true));
    canvas.addEventListener('contextmenu', event => event.preventDefault());
  }
}
