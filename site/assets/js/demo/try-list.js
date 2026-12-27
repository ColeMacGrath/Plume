import { Performer } from './performer.js';

/** Joins a device with its list of gestures. The ghost finger plays them until the visitor takes over. */
export class TryList {
  #hasPlayed = false;

  /** `list` holds a button with `data-scene` for each gesture. */
  constructor(device, list, { finger, calm }) {
    this.device = device;
    this.buttons = [...list.querySelectorAll('[data-scene]')];
    this.performer = new Performer(device.stage, finger);
    this.performer.onscene = name => {
      for (const button of this.buttons) {
        const isCurrent = button.dataset.scene === name;
        button.setAttribute('aria-pressed', String(isCurrent));
        // On small screens the list is one line, and the current gesture moves into view.
        if (isCurrent) list.scrollTo({ left: button.offsetLeft - list.offsetLeft - 20, behavior: calm.on ? 'instant' : 'smooth' });
      }
      list.classList.toggle('playing', !!name);
    };
    for (const button of this.buttons) button.addEventListener('click', () => this.play([button.dataset.scene]));
    device.onframe = seconds => this.performer.step(seconds);
    device.ontouch = () => this.stop();
    device.onseen = isSeen => {
      if (!isSeen) return this.performer.stop();
      // Nobody who prefers less motion gets a show without asking for it.
      if (this.#hasPlayed || calm.on) return;
      this.#hasPlayed = true;
      this.play(this.buttons.map(button => button.dataset.scene));
    };
  }

  /** Ends the show. It won't begin by itself again. */
  stop() {
    this.#hasPlayed = true;
    this.performer.stop();
  }

  play(names) {
    this.performer.play(names);
    this.device.wake();
  }
}
