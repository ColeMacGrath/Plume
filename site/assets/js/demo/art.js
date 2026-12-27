/** The pictures of the made-up websites. All of them are drawn here, so nothing belongs to anyone else. */
const mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t);
const rgb = (color, alpha = 1) => `rgb(${color.map(Math.round).join(' ')} / ${alpha})`;
const shade = (c, x0, y0, x1, y1, stops) => {
  const fill = c.createLinearGradient(x0, y0, x1, y1);
  stops.forEach(([at, color]) => fill.addColorStop(at, color));
  return fill;
};

/** A feather made of single barbs. `phase` moves the places where it splits. */
export function feather(c, x, y, w, h, { from = [255, 244, 230], to = [255, 138, 92], phase = 0 } = {}) {
  const start = [x + w * 0.2, y + h * 0.98], bend = [x + w * 0.38, y + h * 0.42], end = [x + w * 0.8, y + h * 0.03];
  const at = t => [0, 1].map(i => (1 - t) ** 2 * start[i] + 2 * (1 - t) * t * bend[i] + t * t * end[i]);
  const size = Math.min(w, h * 0.72), count = Math.round(150 + size / 5);
  c.save();
  c.lineCap = 'round';
  for (let i = 0; i < count; i++) {
    const t = 0.17 + 0.83 * i / count, [px, py] = at(t), [qx, qy] = at(Math.min(1, t + 0.01));
    const angle = Math.atan2(qy - py, qx - px), body = Math.sin(Math.PI * Math.min(1, (t - 0.17) / 0.83 * 0.93 + 0.07)) ** 0.62;
    for (const side of [-1, 1]) {
      const split = Math.sin(t * 23 + side * 2.1 + phase) > 0.93 || Math.sin(t * 11 - side + phase) > 0.985;
      const length = size * (side < 0 ? 0.3 : 0.4) * body * (1 + 0.035 * Math.sin(i * 1.7 + side)) * (split ? 0.72 : 1);
      const spread = side * (0.72 - 0.34 * t) + (split ? side * 0.12 : 0);
      const ex = px + Math.cos(angle + spread) * length, ey = py + Math.sin(angle + spread) * length;
      const mx = px + Math.cos(angle + spread * 1.75) * length * 0.52, my = py + Math.sin(angle + spread * 1.75) * length * 0.52;
      const tone = mix(from, to, Math.min(1, Math.max(0, t * 1.15 - 0.12)));
      c.strokeStyle = shade(c, px, py, ex, ey, [[0, rgb(tone, 0.95)], [1, rgb(mix(tone, to, 0.45), 0.5)]]);
      c.lineWidth = size * 0.0062;
      c.beginPath(); c.moveTo(px, py); c.quadraticCurveTo(mx, my, ex, ey); c.stroke();
    }
  }
  c.strokeStyle = '#fffaf2';
  c.lineWidth = size * 0.013;
  c.beginPath(); c.moveTo(...start); c.quadraticCurveTo(...bend, ...end); c.stroke();
  c.restore();
}

/** A moon over lines of water that rise toward it. */
export function tides(c, x, y, w, h) {
  const mx = x + w * 0.54, my = y + h * 0.3, r = Math.min(w * 0.27, h * 0.25);
  const glow = c.createRadialGradient(mx, my, r * 0.8, mx, my, r * 2.5);
  glow.addColorStop(0, 'rgb(255 141 112 / .38)');
  glow.addColorStop(1, 'rgb(255 141 112 / 0)');
  c.fillStyle = glow; c.fillRect(mx - r * 2.5, my - r * 2.5, r * 5, r * 5);
  c.fillStyle = shade(c, mx - r, my - r, mx + r * 0.6, my + r, [[0, '#ffd9b8'], [0.5, '#ff9a78'], [1, '#e2506a']]);
  c.beginPath(); c.arc(mx, my, r, 0, 7); c.fill();
  c.lineCap = 'round';
  const lines = 25;
  for (let i = 0; i < lines; i++) {
    const depth = i / (lines - 1), base = y + h * (0.53 + 0.45 * depth ** 1.25), points = [];
    for (let px = 0; px <= w; px += 4) {
      const near = Math.exp(-(((x + px - mx) / (w * (0.16 + 0.2 * depth))) ** 2));
      const wave = Math.sin(px / w * 9 + i * 0.9) * 0.5 + Math.sin(px / w * 21 - i * 1.7) * 0.22;
      points.push([x + px, base - near * h * 0.055 * (1 - depth * 0.7) + wave * h * 0.008 * (0.5 + depth * 1.9)]);
    }
    const edge = (mx - x) / w, warm = `rgb(255 ${Math.round(176 - depth * 20)} 140 / ${1 - depth * 0.35})`, cold = 'rgb(160 165 255 / .55)', none = 'rgb(160 165 255 / 0)';
    const reach = 0.1 + depth * 0.13;
    c.strokeStyle = shade(c, x, 0, x + w, 0, [[0, none], [0.09, cold], [Math.max(0.1, edge - reach * 1.6), cold], [edge, warm], [Math.min(0.9, edge + reach * 1.6), cold], [0.91, cold], [1, none]]);
    c.lineWidth = 1.2 + depth * 2.6;
    c.beginPath(); points.forEach((p, n) => n ? c.lineTo(...p) : c.moveTo(...p)); c.stroke();
  }
}

/** Dunes at evening, seen through an arch. */
export function dunes(c, x, y, w, h) {
  c.save();
  c.beginPath(); c.roundRect(x, y, w, h, [w / 2, w / 2, 26, 26]); c.clip();
  c.fillStyle = shade(c, 0, y, 0, y + h * 0.7, [[0, '#7a2a52'], [0.4, '#e2553f'], [0.75, '#ffa35c'], [1, '#ffd694']]);
  c.fillRect(x, y, w, h);
  c.fillStyle = '#fff1cf';
  c.beginPath(); c.arc(x + w * 0.6, y + h * 0.4, w * 0.13, 0, 7); c.fill();
  const layers = [['#f08a55', '#d9643f', 0.52, 0.045, 1.1, 0.4], ['#e56c43', '#b64338', 0.6, 0.06, 0.85, 2.1], ['#c94a3a', '#8b2c3c', 0.7, 0.075, 0.7, 4.0], ['#8f2f42', '#571c39', 0.82, 0.07, 0.6, 5.6]];
  for (const [light, dark, base, height, speed, shift] of layers) {
    const crest = t => y + h * (base - height * (Math.sin(t * 6.283 * speed + shift) + 0.35 * Math.sin(t * 13 * speed + shift * 2)));
    c.fillStyle = shade(c, 0, y + h * (base - height), 0, y + h * (base + 0.24), [[0, light], [1, dark]]);
    c.beginPath(); c.moveTo(x, y + h);
    for (let t = 0; t <= 1.001; t += 0.02) c.lineTo(x + w * t, crest(t));
    c.lineTo(x + w, y + h); c.fill();
    // The side away from the sun, with an edge that runs down like sliding sand.
    c.fillStyle = dark;
    for (let t = 0.02; t < 1; t += 0.02) {
      if (!(crest(t) < crest(t - 0.02) && crest(t) <= crest(t + 0.02))) continue;
      c.beginPath(); c.moveTo(x + w * t, crest(t));
      for (let s = t; s > t - 0.32; s -= 0.02) c.lineTo(x + w * s, crest(s));
      c.bezierCurveTo(x + w * (t - 0.2), y + h * (base + 0.1), x + w * (t - 0.02), y + h * (base + 0.05), x + w * (t - 0.09), y + h * (base + 0.26));
      c.bezierCurveTo(x + w * (t + 0.05), y + h * (base + 0.1), x + w * (t - 0.03), y + h * (base + 0.02), x + w * t, crest(t));
      c.fill();
    }
  }
  c.restore();
}

function slice(c, x, y, r, rind, flesh, deep, turn) {
  c.fillStyle = 'rgb(120 60 0 / .13)'; c.beginPath(); c.ellipse(x + r * 0.07, y + r * 0.12, r, r, 0, 0, 7); c.fill();
  c.fillStyle = rind; c.beginPath(); c.arc(x, y, r, 0, 7); c.fill();
  c.fillStyle = '#fff6dc'; c.beginPath(); c.arc(x, y, r * 0.91, 0, 7); c.fill();
  const count = 10;
  c.lineJoin = 'round';
  for (let i = 0; i < count; i++) {
    const a = turn + i / count * 6.2832, half = 3.1416 / count - 0.075, inner = r * 0.13, outer = r * 0.78;
    const fill = c.createRadialGradient(x, y, inner, x, y, outer);
    fill.addColorStop(0, flesh); fill.addColorStop(1, deep);
    c.fillStyle = c.strokeStyle = fill;
    c.lineWidth = r * 0.07;
    c.beginPath(); c.moveTo(x + Math.cos(a) * inner, y + Math.sin(a) * inner); c.arc(x, y, outer, a - half, a + half); c.closePath(); c.fill(); c.stroke();
    c.strokeStyle = 'rgb(255 255 255 / .35)'; c.lineWidth = r * 0.012;
    for (const s of [-0.5, 0.1, 0.6]) {
      c.beginPath(); c.moveTo(x + Math.cos(a + half * s) * r * 0.36, y + Math.sin(a + half * s) * r * 0.36);
      c.lineTo(x + Math.cos(a + half * s) * r * 0.66, y + Math.sin(a + half * s) * r * 0.66); c.stroke();
    }
  }
}

function leaf(c, x, y, size, turn) {
  c.save(); c.translate(x, y); c.rotate(turn);
  c.fillStyle = shade(c, 0, -size * 0.3, 0, size * 0.3, [[0, '#3f9a5c'], [0.5, '#2c7f4c'], [0.51, '#216a40'], [1, '#1b5a36']]);
  c.beginPath(); c.moveTo(0, 0); c.quadraticCurveTo(size * 0.45, -size * 0.42, size, 0); c.quadraticCurveTo(size * 0.45, size * 0.42, 0, 0); c.fill();
  c.restore();
}

/** Slices of citrus with leaves. */
export function citrus(c, x, y, w, h) {
  const u = Math.min(w, h * 1.05), X = f => x + (w - u) / 2 + u * f, Y = f => y + (h - u * 0.95) / 2 + u * f;
  leaf(c, X(0.62), Y(0.18), u * 0.3, -0.5);
  leaf(c, X(0.3), Y(0.75), u * 0.3, 2.5);
  leaf(c, X(0.75), Y(0.66), u * 0.24, 0.9);
  slice(c, X(0.36), Y(0.4), u * 0.32, '#ff8a1f', '#ffb347', '#ff7a1a', 0.2);
  slice(c, X(0.79), Y(0.38), u * 0.17, '#a8cf3a', '#dcee8a', '#a9d04a', 0.5);
  slice(c, X(0.66), Y(0.72), u * 0.22, '#f0506a', '#ff8f8a', '#e83e5e', 0.05);
}
