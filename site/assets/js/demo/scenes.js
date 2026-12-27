/**
 * What the ghost finger can show. A scene is a list of steps, so a new gesture is a new entry here.
 *
 * - `down` and `glide` go to a button by its name, to an item of the open strip by its number, or to a place that a
 *   function finds on the stage. Numbers after it are the seconds it takes.
 * - `flick` is a glide that starts at once. A slow start would count as holding.
 * - `wait` and `up` do what they say. `do` changes the stage directly.
 */
const start = site => ['do', stage => stage.begin(site)];
const card = index => stage => { const { x, y } = stage.bar.gridCard(index); return [x, y]; };
const beside = (control, dx, dy) => stage => { const { x, y } = stage.bar.rest(control); return [x + dx, y + dy]; };

export const scenes = {
  /** Hold, slide along the items, let go on New tab. */
  choose: [
    start('fieldnotes'), ['wait', 0.5], ['down', 'main'], ['wait', 0.75],
    ['glide', 1, 0.42], ['wait', 0.32], ['glide', 2, 0.24], ['wait', 0.36], ['glide', 3, 0.24], ['wait', 0.6], ['up'], ['wait', 1.5],
  ],
  /** From the address to Tabs in one movement, then to a tab. */
  reach: [
    start('longshadows'), ['wait', 0.5], ['down', 'main'], ['wait', 0.6], ['glide', 'tabs', 0.45], ['wait', 0.6],
    ['glide', 3, 0.36], ['wait', 0.22], ['glide', 2, 0.24], ['wait', 0.22], ['glide', 1, 0.24], ['wait', 0.5], ['up'], ['wait', 1.5],
  ],
  /** Swipe the address to the next tab. */
  swipe: [
    start('tidewater'), ['wait', 0.5], ['down', beside('main', 50, 0)], ['wait', 0.06], ['flick', beside('main', -70, 0), 0.42], ['up'], ['wait', 1.1],
    ['down', beside('main', 50, 0)], ['wait', 0.06], ['flick', beside('main', -70, 0), 0.42], ['up'], ['wait', 1.2],
  ],
  /** Drag up for all tabs, then tap a card. */
  all: [
    start('orchard'), ['wait', 0.5], ['down', 'main'], ['wait', 0.06], ['flick', beside('main', 6, -170), 0.7], ['wait', 0.35],
    ['glide', beside('main', 10, -300), 0.5], ['up'], ['wait', 1.2], ['down', card(1)], ['wait', 0.1], ['up'], ['wait', 1.3],
  ],
  /** Slide back and nothing happens. */
  cancel: [
    start('orchard'), ['wait', 0.5], ['down', 'main'], ['wait', 0.6], ['glide', 5, 0.45], ['wait', 0.7], ['glide', 'main', 0.4], ['wait', 0.5], ['up'], ['wait', 1.2],
  ],
  /** The column of an iPhone Duo: hold Tabs, slide to one. */
  column: [
    start('tidewater'), ['wait', 0.5], ['down', 'tabs'], ['wait', 0.65], ['glide', 3, 0.34], ['wait', 0.26], ['glide', 2, 0.22], ['wait', 0.26],
    ['glide', 1, 0.22], ['wait', 0.24], ['glide', 0, 0.22], ['wait', 0.55], ['up'], ['wait', 1.4],
  ],
  /** From Tabs to Spaces and into another space, without lifting the finger. */
  space: [
    start('fieldnotes'), ['wait', 0.5], ['down', 'tabs'], ['wait', 0.6], ['glide', 'spaces', 0.34], ['wait', 0.6], ['glide', 1, 0.36], ['wait', 0.6], ['up'], ['wait', 1.6],
  ],
  /** The address opens its actions, close to the thumb. */
  address: [
    start('longshadows'), ['wait', 0.5], ['down', 'main'], ['wait', 0.65], ['glide', 0, 0.42], ['wait', 0.28], ['glide', 1, 0.22], ['wait', 0.28],
    ['glide', 2, 0.22], ['wait', 0.55], ['up'], ['wait', 1.8],
  ],
};
