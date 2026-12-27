/** Connects the parts of a page. Every decision lives in the parts themselves. */
import { Clock } from './core/clock.js';
import { Preference } from './core/preference.js';
import { Journey } from './light/journey.js';
import { moments } from './light/moments.js';
import { StillLight } from './light/still-light.js';
import { WebGLLight } from './light/webgl-light.js';
import { DayArc } from './ui/day-arc.js';
import { LiquidMenu } from './ui/liquid-menu.js';
import { ReadingPlace } from './ui/reading-place.js';

const sections = [...document.querySelectorAll('[data-moment]')];
const canvas = document.querySelector('.light');

const clock = new Clock();
const calm = new Preference('(prefers-reduced-motion: reduce)');
const dark = new Preference('(prefers-color-scheme: dark)');

const journey = new Journey({
  moments: sections.map(section => moments[section.dataset.moment]),
  renderer: WebGLLight.create(canvas) ?? new StillLight(),
  clock, calm, dark,
});

const menu = document.querySelector('.top nav');
if (menu) new LiquidMenu(menu, { clock, calm });

const arc = document.querySelector('.arc');
const dayArc = arc && new DayArc(arc);
new ReadingPlace(sections, (place, first) => {
  journey.go(place, { atOnce: first });
  dayArc?.show(place);
});

if (matchMedia('(hover: hover)').matches) {
  addEventListener('pointermove', event =>
    journey.lean(event.clientX / innerWidth * 2 - 1, event.clientY / innerHeight * 2 - 1), { passive: true });
}

// Only a page with a device loads the code for it, and only after the first picture is on screen.
if (document.querySelector('.phone, .duo, .mac')) import('./demo/present.js').then(({ present }) => present({ clock, calm, dark }));
