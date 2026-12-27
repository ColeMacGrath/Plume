/** Tells how far the reader is through the sections: 0 in the first, 1 in the second, 0.5 halfway. */
export class ReadingPlace {
  constructor(sections, moved) {
    this.sections = sections;
    this.moved = moved;
    addEventListener('scroll', () => this.tell(), { passive: true });
    addEventListener('resize', () => this.tell());
    this.tell(true);
  }

  tell(first = false) {
    // All positions are read together, before anything changes, so the browser lays out the page only once.
    const tops = this.sections.map(section => section.getBoundingClientRect().top);
    let place = tops.length - 1;
    if (tops[0] >= 0) place = 0;
    else for (let i = 1; i < tops.length; i++) {
      if (tops[i] <= 0) continue;
      place = i - 1 + Math.max(0, 1 - tops[i] / Math.min(innerHeight, tops[i] - tops[i - 1]));
      break;
    }
    this.moved(place, first);
  }
}
