/** Turns moments into the plain numbers one frame needs. No drawing happens here. */
const mix = (a, b, t) => a + (b - a) * t;
const blend = (a, b, t) => a.map((value, i) => mix(value, b[i], t));
const color = hex => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255);

/** How much of a strand is color, violet and ember, on a light and on a dark icon. */
const GLASS = { light: [0.68, 0.87], dark: [0.73, 0.92] };

function numbers(moment, dark, tall) {
  const look = moment[dark ? 'dark' : 'light'], size = tall ? 'tall' : 'wide';
  return {
    sky: look.sky.flatMap(color), sun: look.sun.flatMap(color), glow: color(look.glow),
    place: moment.sun[size], feather: moment.feather[size],
    shape: [0, 0, moment.haze, moment.stars],
    fan: moment.fan ?? [0, 0, 0],
    glass: [...GLASS[dark ? 'dark' : 'light'], moment.tile ?? 0],
  };
}

/** The scene at `day`, where 0 is the first moment, 1 the second and 0.5 halfway between them. */
export function sceneAt(list, day, { dark, tall }) {
  const at = Math.max(0, Math.min(list.length - 1, day)), first = Math.floor(at), t = at - first;
  const from = numbers(list[first], dark, tall), to = numbers(list[Math.min(first + 1, list.length - 1)], dark, tall);
  return Object.fromEntries(Object.keys(from).map(key => [key, blend(from[key], to[key], t)]));
}
