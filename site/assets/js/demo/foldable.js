import { Spring } from '../core/spring.js';
import { shapes } from './geometry.js';

/**
 * Opens and closes an iPhone Duo like a book. The right half never moves, so the buttons stay under the thumb. The
 * front of the leaf shows the outer screen, its back the left half of the inner one.
 */
export class Foldable {
  #angle = new Spring(0, 0.85, 0.94, 0.0008);
  #isMoving = false;

  constructor(device, element, { button, clock, calm }) {
    Object.assign(this, { device, element, button, clock, calm });
    [this.front, this.back] = element.querySelectorAll('.leaf canvas');
    button.addEventListener('click', () => this.toggle());
    clock.add(seconds => this.#step(seconds));
    this.#show();
  }

  isOpen = false;
  /** Called before it opens or closes. */
  onbegin = null;
  /** Called with `isOpen` after it has opened or closed. */
  onchange = null;

  toggle() {
    this.onbegin?.();
    this.isOpen = !this.isOpen;
    this.button.setAttribute('aria-pressed', String(this.isOpen));
    if (!this.#isMoving) this.#prepare();
    this.#angle.target = this.isOpen ? 1 : 0;
    if (this.calm.on) this.#angle.snap(this.#angle.target);
    this.clock.wake();
  }

  /** Takes a picture of both screens. The leaf carries them while it moves. */
  #prepare() {
    const { device, element } = this;
    this.#shape(shapes.duoClosed);
    copy(device, this.front, 0, 1);
    this.#shape(shapes.duoOpen);
    copy(device, this.back, 0, 0.5);
    element.classList.add('folding');
    this.#isMoving = true;
  }

  #shape(shape) {
    this.element.classList.toggle('open', shape === shapes.duoOpen);
    if (this.device.stage.shape !== shape) this.device.setShape(shape);
    this.device.draw();
  }

  #step(seconds) {
    if (!this.#isMoving) return false;
    const moving = this.#angle.step(seconds);
    this.#show();
    if (moving) return true;
    this.#isMoving = false;
    this.#shape(this.isOpen ? shapes.duoOpen : shapes.duoClosed);
    this.element.classList.remove('folding');
    this.device.wake();
    this.onchange?.(this.isOpen);
    return false;
  }

  #show() {
    this.element.style.setProperty('--open', this.#angle.value.toFixed(4));
  }
}

/** Copies a part of the live screen, from `left` to `right` as shares of its width. */
function copy({ screen }, canvas, left, right) {
  const { width, height } = screen.inkCanvas, part = Math.round(width * (right - left));
  canvas.width = part;
  canvas.height = height;
  const c = canvas.getContext('2d');
  for (const layer of [screen.glass.canvas, screen.inkCanvas]) c.drawImage(layer, width * left, 0, part, height, 0, 0, part, height);
}
