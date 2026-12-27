/** Connects the parts of a quiet page. It has no live light and no devices, so it opens at once. */
import { Clock } from './core/clock.js';
import { Preference } from './core/preference.js';
import { LiquidMenu } from './ui/liquid-menu.js';

const menu = document.querySelector('.top nav');
if (menu) new LiquidMenu(menu, { clock: new Clock(), calm: new Preference('(prefers-reduced-motion: reduce)') });
