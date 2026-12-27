/** Runs work once per frame, and only while something moves. With nothing left to move it stops completely. */
export class Clock {
  #works = new Set();
  #frame = 0;
  #last = 0;

  /** `work(seconds, now)` returns true while it still has something to move. */
  add(work) {
    this.#works.add(work);
    this.wake();
  }

  wake() {
    if (this.#frame || document.hidden) return;
    this.#last = 0;
    this.#frame = requestAnimationFrame(this.#tick);
  }

  #tick = now => {
    // A long pause must not become one huge step.
    const seconds = this.#last ? Math.min(0.05, (now - this.#last) / 1000) : 1 / 60;
    this.#last = now;
    let busy = false;
    for (const work of this.#works) busy = work(seconds, now) || busy;
    this.#frame = busy && !document.hidden ? requestAnimationFrame(this.#tick) : 0;
  };
}
