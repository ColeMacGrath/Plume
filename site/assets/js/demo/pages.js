import { citrus, dunes, feather, tides } from './art.js';

const serif = 'ui-serif, "New York", Georgia, serif', sans = 'system-ui, -apple-system, "Segoe UI", sans-serif';
const wide = '"Plume Display", system-ui, sans-serif', round = 'ui-rounded, "SF Pro Rounded", system-ui, sans-serif';

/**
 * The made-up websites. Each one stands on a single color, so it also fills the column beside the page on an
 * iPhone Duo: Plume continues the background of a page there.
 */
export const sites = {
  fieldnotes: {
    host: 'fieldnotes.example', name: 'Fieldnotes', letter: 'F', icon: '#e8703f', ground: '#0e3f47', ink: '#fff6ea', quiet: '#a9cdce', dark: true, art: feather,
    title: 'How a feather holds the wind', font: `500 {} ${serif}`, size: 47, wideSize: 64, shape: 1.02,
    text: ['Run a finger against the grain and the surface splits into strands. Stroke it the other way and tiny hooks catch again.', 'A single flight feather can carry more than a million of them. Birds close the gaps with their beak, every morning, one by one.'],
  },
  tidewater: {
    host: 'tidewater.example', name: 'Tidewater', letter: 'T', icon: '#5b62e0', ground: '#191b57', ink: '#f4f1ff', quiet: '#aab0f2', dark: true, art: tides,
    title: 'Low water at 6:12', font: `600 {} ${wide}`, size: 45, wideSize: 60, shape: 1.12,
    text: ['Tonight the moon pulls a little harder. The harbor empties to the second step and the old mooring rings come out to dry.', 'Walk out before sunrise and be back by eight. The water returns faster than it leaves.'],
  },
  longshadows: {
    host: 'longshadows.example', name: 'Long Shadows', letter: 'L', icon: '#a5344a', ground: '#ffd9b5', ink: '#4a1730', quiet: '#93506a', dark: false, art: dunes,
    title: 'Four nights in the dunes', font: `italic 500 {} ${serif}`, size: 48, wideSize: 64, shape: 1.1,
    text: ['The wind moves a dune about ten meters a year. You can hear it work at night, grain by grain, like rain that never lands.', 'We carried water for three days and stayed for four.'],
  },
  orchard: {
    host: 'orchard.example', name: 'Orchard Street', letter: 'O', icon: '#e8871e', ground: '#ffe07a', ink: '#3b2a06', quiet: '#82651c', dark: false, art: citrus,
    title: 'Winter is for citrus', font: `800 {} ${round}`, size: 49, wideSize: 66, shape: 0.98,
    text: ['Blood oranges, green lemons and one very serious grapefruit. Picked on Tuesday, on your table by Friday.', 'Boxes start at three kilos. The leaves stay on, because they smell of the whole tree.'],
  },
};

const place = (font, size) => font.replace('{}', `${size}px`);

function lines(c, text, width) {
  const found = [''];
  for (const word of text.split(' ')) {
    const longer = found.at(-1) ? `${found.at(-1)} ${word}` : word;
    if (found.at(-1) && c.measureText(longer).width > width) found.push(word);
    else found[found.length - 1] = longer;
  }
  return found;
}

function write(c, text, x, y, width, height) {
  const all = lines(c, text, width);
  all.forEach((line, i) => c.fillText(line, x, y + i * height));
  return y + all.length * height;
}

/** Makes a canvas for a drawing of `width` by `height` points. */
function sheet(width, height, scale) {
  const canvas = document.createElement('canvas');
  canvas.width = Math.round(width * scale);
  canvas.height = Math.round(height * scale);
  const c = canvas.getContext('2d');
  c.scale(canvas.width / width, canvas.height / height);
  return [canvas, c];
}

/** Draws a website for a screen. The result is taller than the screen, so it can scroll. */
export function drawSite(id, bar, scale) {
  const site = sites[id], height = bar.width > 560 ? 1040 : bar.height * 1.75;
  const [canvas, c] = sheet(bar.width, height, scale);
  const margin = bar.width > 560 ? 48 : 26, room = bar.width - bar.railWidth - margin * 2, top = bar.top + 14;
  c.fillStyle = site.ground;
  c.fillRect(0, 0, bar.width, height);
  c.fillStyle = site.ink;
  c.font = `600 16px ${sans}`;
  c.fillText(site.name, margin, top + 24);
  c.fillStyle = site.quiet;
  c.font = `500 15px ${sans}`;
  c.textAlign = 'right';
  // A narrow half of a split view has room for the name only.
  if (room > 290) c.fillText('Journal    About', margin + room, top + 24);
  c.textAlign = 'left';
  const isWide = bar.width > 560, column = isWide ? room * 0.46 : room;
  const size = isWide ? site.wideSize : site.size;
  const body = (x, y, width) => {
    c.fillStyle = site.dark ? site.ink : site.ink;
    c.font = `400 19px ${sans}`;
    for (const text of site.text) y = write(c, text, x, y, width, 29) + 14;
    return y;
  };
  if (isWide) {
    const art = Math.min(room - column - 24, 520), y = top + 62;
    site.art(c, margin + room - art, y, art, Math.min(art * site.shape, 520));
    c.fillStyle = site.ink;
    c.font = place(site.font, size);
    c.letterSpacing = `${-size * 0.03}px`;
    const end = write(c, site.title, margin, y + size * 1.25, column, size * 1.04);
    c.letterSpacing = '0px';
    body(margin, end + 4, column * 0.94);
  } else {
    c.fillStyle = site.ink;
    c.font = place(site.font, size);
    c.letterSpacing = `${-size * 0.03}px`;
    let y = write(c, site.title, margin, top + 58 + size * 0.75, room, size * 1.04) - size * 0.5;
    c.letterSpacing = '0px';
    const art = room * site.shape;
    site.art(c, margin, y, room, art);
    y = body(margin, y + art + 46, room);
    site.art(c, margin + room * 0.2, y + 10, room * 0.6, room * 0.6 * site.shape, { phase: 2 });
  }
  return { canvas, height };
}

const day = () => new Date().toLocaleDateString(document.documentElement.lang || 'en', { weekday: 'long', month: 'long', day: 'numeric' });
const alpha = (color, share) => `rgb(${color.map(v => Math.round(v * 255)).join(' ')} / ${share})`;

/** The start page of a space: its color, its letter, its name and the day. */
export function drawStart(space, bar, scale, dark, words) {
  const height = bar.height, [canvas, c] = sheet(bar.width, height, scale), night = dark || space.isPrivate;
  c.fillStyle = night ? '#000' : '#fff';
  c.fillRect(0, 0, bar.width, height);
  const fill = c.createLinearGradient(0, 0, 0, height);
  fill.addColorStop(0, alpha(space.color, night ? 0.42 : 0.32));
  fill.addColorStop(1, alpha(space.color, night ? 0.1 : 0.06));
  c.fillStyle = fill;
  c.fillRect(0, 0, bar.width, height);
  const x = (bar.width - bar.railWidth) / 2, y = height * (bar.rail ? 0.32 : 0.37);
  c.textAlign = 'center';
  c.fillStyle = alpha(space.color, night ? 0.5 : 0.18);
  c.beginPath(); c.arc(x, y, 38, 0, 7); c.fill();
  c.fillStyle = night ? '#fff' : alpha(space.color, 1);
  c.font = `600 21px ${round}`;
  c.fillText(space.letter ?? '', x, y + 7);
  c.fillStyle = night ? '#fff' : '#000';
  c.font = `700 34px ${sans}`;
  c.fillText(space.name, x, y + 80);
  c.fillStyle = night ? 'rgb(235 235 245 / .6)' : 'rgb(60 60 67 / .6)';
  c.font = `400 17px ${sans}`;
  c.fillText(space.isPrivate ? words.nothingKept : day(), x, y + 114);
  return { canvas, height };
}

/** The icon of a tab: a letter on a color. */
export function tabIcon(c, tab, x, y, side) {
  const site = sites[tab.site];
  c.fillStyle = site ? site.icon : '#8a979b';
  c.beginPath(); c.roundRect(x - side / 2, y - side / 2, side, side, side * 0.28); c.fill();
  c.fillStyle = '#fff';
  c.font = `700 ${side * 0.55}px ${round}`;
  c.save();
  c.textAlign = 'center';
  c.textBaseline = 'middle';
  c.fillText(site ? site.letter : '+', x, y + side * 0.03);
  c.restore();
}

/** All tabs as cards. `picture` gives the page of a tab. */
export function drawGrid(space, tabs, bar, scale, dark, picture) {
  const height = bar.height, [canvas, c] = sheet(bar.width, height, scale), night = dark || space.isPrivate;
  c.fillStyle = night ? '#000' : '#fff';
  c.fillRect(0, 0, bar.width, height);
  const fill = c.createLinearGradient(0, 0, 0, height);
  fill.addColorStop(0, alpha(space.color, 0.35));
  fill.addColorStop(1, alpha(space.color, 0.12));
  c.fillStyle = fill;
  c.fillRect(0, 0, bar.width, height);
  c.fillStyle = night ? '#fff' : '#000';
  c.font = `700 28px ${sans}`;
  c.fillText(space.name, bar.width > 560 ? 32 : 18, Math.max(bar.top, 16) + 36);
  tabs.forEach((tab, index) => {
    const card = bar.gridCard(index), x = card.x - card.w / 2, y = card.y - card.h / 2, page = picture(tab);
    c.save();
    c.beginPath(); c.roundRect(x, y, card.w, card.h, card.r); c.clip();
    const share = page.canvas.width / card.w;
    c.drawImage(page.canvas, 0, 0, page.canvas.width, Math.min(page.canvas.height, card.h * share), x, y, card.w, Math.min(card.h, page.canvas.height / share));
    c.restore();
    c.font = `${index === space.current ? 600 : 400} 14px ${sans}`;
    c.textAlign = 'left';
    const name = sites[tab.site]?.name ?? tab.title, width = c.measureText(name).width, left = card.x - (width + 24) / 2;
    c.fillStyle = night ? '#fff' : '#000';
    c.fillText(name, left + 25, y + card.h + 21);
    tabIcon(c, tab, left + 9, y + card.h + 16, 18);
    c.textAlign = 'left';
  });
  return { canvas, height };
}
