/** The small arc that shows the time of day. Its links work without this script. */
export class DayArc {
  #links;
  #now = -1;

  constructor(nav) {
    this.nav = nav;
    this.#links = [...nav.querySelectorAll('a')];
  }

  show(place) {
    const last = Math.max(1, this.#links.length - 1), now = Math.round(place);
    this.nav.style.setProperty('--day', (place / last).toFixed(4));
    if (now === this.#now) return;
    this.#now = now;
    this.#links.forEach((link, i) => i === now ? link.setAttribute('aria-current', 'true') : link.removeAttribute('aria-current'));
  }
}
