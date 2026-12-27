/** The pictures on the buttons, drawn on a square of 24 points in the manner of the system's own symbols. */
const paths = {
  slider: 'M3.500 6.500h17M3.500 12h17M3.500 17.500h17|C15.500 6.500 2M8.500 12 2M15.500 17.500 2',
  search: 'M10.500 4a6.500 6.500 0 1 1 0 13 6.500 6.500 0 0 1 0-13M15.300 15.300l5 5',
  reload: 'M18.900 9.200a7.700 7.700 0 1 0 .8 4.300M19.800 4.300v5.200h-5.200',
  share: 'M12 14.500V2.800M8.300 6.300L12 2.600l3.700 3.700M8.500 9.500H7a2 2 0 0 0-2 2v7.800a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-7.800a2 2 0 0 0-2-2h-1.500',
  copy: 'M8.700 17.500H7a2.200 2.200 0 0 1-2.200-2.200V5A2.200 2.200 0 0 1 7 2.800h3.600L15 7.200M10.900 7.200h3.300l5 5v6.900a2.200 2.200 0 0 1-2.200 2.200h-6.100a2.200 2.200 0 0 1-2.200-2.200V9.400a2.200 2.200 0 0 1 2.200-2.200M14 7.400v3.400a1.600 1.600 0 0 0 1.600 1.600H19',
  plus: 'M12 4v16M4 12h16',
  more: 'D5 12M12 12M19 12',
  close: 'M5 5l14 14M19 5L5 19',
  closeAll: 'M7.200 3.500h9.600a3.700 3.700 0 0 1 3.700 3.700v9.600a3.700 3.700 0 0 1-3.700 3.700H7.200a3.700 3.700 0 0 1-3.700-3.700V7.200a3.700 3.700 0 0 1 3.700-3.700M8.800 8.800l6.400 6.400M15.200 8.800l-6.400 6.400',
  up: 'M8 13.200L12 11l4 2.200',
  side: 'M13.200 8L11 12l2.200 4',
  check: 'M5 13l4.700 5.500L19 5.500',
  pin: 'M8.500 3.500h7M9.500 3.500l.6 6.300c-2.300 1-3.600 2.400-3.600 4.200h11c0-1.800-1.300-3.200-3.600-4.200l.6-6.300M12 14v6.500',
  split: 'M6 4.500h12a2.500 2.500 0 0 1 2.500 2.500v10a2.500 2.500 0 0 1-2.500 2.500H6A2.500 2.500 0 0 1 3.500 17V7A2.500 2.500 0 0 1 6 4.500M3.500 12h17',
  find: 'M10 3.500a6.500 6.500 0 1 1 0 13 6.500 6.500 0 0 1 0-13M15 15l5.500 5.500M7.500 8.700h5M7.500 11.300h3',
  size: 'M2.500 18l3.600-9.500L9.700 18M3.800 15h4.600M11 18l5-13 5 13M12.700 13.700h6.600',
  download: 'M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18M12 7.500v8.500M8.700 12.800l3.300 3.300 3.300-3.300',
  history: 'M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18M12 7v5H8',
  book: 'M12 6.300C10.500 4.900 7 4.400 3 5v13.200c4-.6 7.500-.1 9 1.300 1.500-1.400 5-1.900 9-1.300V5c-4-.6-7.500-.1-9 1.300M12 6.300v13.200',
  print: 'M7 8V4.500h10V8M7 17H5.500a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2h13a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2H17M7.500 13.500h9v7h-9z',
  spaces: 'M12 3.500l8.500 4.500-8.500 4.500L3.500 8zM3.500 12l8.500 4.500 8.500-4.500M3.500 16l8.500 4.500 8.500-4.500',
  gear: 'M12 8.800a3.200 3.200 0 1 1 0 6.400 3.200 3.200 0 0 1 0-6.400M10.300 3.500h3.400l.6 2.500 1.700 1 2.400-.8 1.700 3-1.800 1.700v2.200l1.800 1.700-1.700 3-2.400-.8-1.700 1-.6 2.500h-3.400L9.700 18 8 17l-2.400.8-1.700-3 1.800-1.700v-2.200L3.900 9.200l1.700-3L8 7l1.700-1z',
  masks: 'F2.500 5.500c3 1 6 1 9-.2.600 5.500.300 10.500-3.500 11.700C3.800 16 2.600 11 2.500 5.500zM12.600 8.300c3 1 5.800 1 8.900 0-.1 5.300-1.300 10-5.300 11.200-2.200-.7-3.300-2.400-3.800-4.400.7-2 .6-4.500.2-6.800z',
};

const cache = new Map();

/** Splits a picture into strokes, dots, rings and filled parts. */
function parts(name) {
  if (cache.has(name)) return cache.get(name);
  const source = paths[name], found = { stroke: null, dots: [], rings: [], fill: null };
  for (const part of source.split('|')) {
    const numbers = () => part.slice(1).split('M').map(p => p.trim().split(' ').map(Number));
    if (part[0] === 'D') found.dots = numbers();
    else if (part[0] === 'C') found.rings = numbers();
    else if (part[0] === 'F') found.fill = new Path2D('M' + part.slice(1));
    else found.stroke = new Path2D(part);
  }
  cache.set(name, found);
  return found;
}

/** Draws a picture around a center in the current stroke color. `weight` is the line in points. */
export function symbol(ink, name, x, y, size, weight = 2) {
  const { stroke, dots, rings, fill } = parts(name), scale = size / 24;
  ink.save();
  ink.translate(x - size / 2, y - size / 2);
  ink.scale(scale, scale);
  ink.lineWidth = weight / scale;
  ink.lineCap = ink.lineJoin = 'round';
  if (stroke) ink.stroke(stroke);
  if (fill) ink.fill(fill, 'evenodd');
  for (const [cx, cy] of dots) { ink.beginPath(); ink.arc(cx, cy, 1.9, 0, 7); ink.fill(); }
  for (const [cx, cy, r] of rings) {
    // The knob of a slider cuts its line, so the glass shows through.
    ink.save();
    ink.globalCompositeOperation = 'destination-out';
    ink.beginPath(); ink.arc(cx, cy, r + 1, 0, 7); ink.fill();
    ink.restore();
    ink.beginPath(); ink.arc(cx, cy, r, 0, 7); ink.stroke();
  }
  ink.restore();
}
