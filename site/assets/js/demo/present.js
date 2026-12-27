import { Device } from './device.js';
import { Foldable } from './foldable.js';
import { presentMac } from './mac.js';
import { shapes } from './geometry.js';
import { TryList } from './try-list.js';
import { words } from './words.js';

/** Brings the devices of a page to life and gives each one its list of gestures. */
export function present({ clock, calm, dark }) {
  const language = words(document.documentElement.lang);
  const make = (element, shape) => {
    const device = element && Device.create(element, { shape, words: language, clock, calm, dark });
    if (!device) { element?.closest('section').classList.add('still'); return null; }
    return { device, list: new TryList(device, element.closest('section').querySelector('.tries'), { finger: element.querySelector('.ghost'), calm }) };
  };
  const phone = make(document.querySelector('.phone'), shapes.phone);

  const mac = document.querySelector('.mac');
  if (mac) presentMac(mac, { words: language, calm, dark });

  const element = document.querySelector('.duo'), duo = make(element, shapes.duoClosed);
  warm([phone, duo].filter(Boolean).map(made => made.device));
  if (!duo) return;
  const foldable = new Foldable(duo.device, element, { button: document.querySelector('#unfold'), clock, calm });
  foldable.onbegin = () => duo.list.stop();
  // Shows at once that the thumb finds everything in the same place.
  foldable.onchange = () => { if (!calm.on) duo.list.play(['column']); };
}

/** Gets the devices ready one by one, and never while the page moves. */
async function warm(devices) {
  let moved = 0;
  addEventListener('scroll', () => { moved = performance.now(); }, { passive: true });
  for (const device of devices) {
    do await new Promise(done => setTimeout(done, 350)); while (performance.now() - moved < 600);
    device.warm();
  }
}
