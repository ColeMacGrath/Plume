/**
 * The moments of the day. A new moment is a new entry here, and nothing else changes.
 *
 * sky: top, middle and bottom. sun: its near, middle and far color. glow: the air around it.
 * sun and feather are placed in heights of the window, once for wide and once for tall windows. x counts from the
 * center. The sun has x, y and a radius. The feather has x, y, the side of its canvas and its turn.
 * fan: how far ocean, violet and ember stand from their place in the icon, as angles.
 * haze: how much cloud. stars: 0 to 1. tile: 1 puts the feather on the tile of the app icon.
 */
export const moments = {
  dawn: {
    sun: { wide: [0.33, 0.66, 0.2], tall: [0.05, 0.38, 0.1] },
    feather: { wide: [0.33, 0.5, 0.98, 0], tall: [0.01, 0.27, 0.43, 0] },
    fan: [-0.05, 0.04, 0.02], haze: 1, stars: 0,
    light: { sky: ['#b9b4f2', '#ddd3fa', '#f9d9e4'], sun: ['#fff7f0', '#ffe3d6', '#ffc4c4'], glow: '#fff4f6' },
    dark: { sky: ['#0e0d26', '#251f4b', '#5a3259'], sun: ['#ffe9d6', '#ffbfae', '#e88aa6'], glow: '#c07bb8' },
  },
  morning: {
    sun: { wide: [0.05, 0.3, 0.12], tall: [0.12, 0.3, 0.1] },
    feather: { wide: [0.46, 0.5, 1.3, 0.55], tall: [0, 0.62, 0.95, 0.5] },
    fan: [-0.2, 0.12, 0.02], haze: 0.75, stars: 0,
    light: { sky: ['#bfdce6', '#e3eff0', '#ffe2cb'], sun: ['#fffaf0', '#fff0da', '#ffdcb8'], glow: '#fff6ec' },
    dark: { sky: ['#08181f', '#12303a', '#5a3022'], sun: ['#ffe6c8', '#ffc690', '#e89058'], glow: '#d9794f' },
  },
  noon: {
    sun: { wide: [0.1, 0.16, 0.12], tall: [0.05, 0.2, 0.1] },
    feather: { wide: [0.3, 0.5, 1.45, -0.7], tall: [0.05, 0.6, 1, -0.6] },
    fan: [-0.16, 0.14, -0.04], haze: 0.85, stars: 0,
    light: { sky: ['#8cc6de', '#cfe8ee', '#ffe6b0'], sun: ['#fffdf4', '#fff6de', '#ffeab4'], glow: '#fff8e6' },
    dark: { sky: ['#0a1d2c', '#16384a', '#6a4322'], sun: ['#ffeecb', '#ffd58e', '#eaa055'], glow: '#d98f4f' },
  },
  day: {
    sun: { wide: [-0.5, 0.18, 0.1], tall: [-0.12, 0.2, 0.08] },
    feather: { wide: [0.5, 0.36, 1.05, 1.0], tall: [0.02, 0.57, 0.72, 1.05] },
    fan: [-0.18, 0.02, 0.16], haze: 0.9, stars: 0,
    light: { sky: ['#9ccbe0', '#dcecec', '#ffd9b0'], sun: ['#fffaf0', '#fff0cf', '#ffdc9c'], glow: '#fff6e2' },
    dark: { sky: ['#0b1a2e', '#1c3350', '#6b3d2c'], sun: ['#ffeac6', '#ffcb84', '#e6934c'], glow: '#d5874c' },
  },
  dusk: {
    sun: { wide: [-0.02, 0.98, 0.24], tall: [-0.1, 0.72, 0.11] },
    feather: { wide: [0.14, 0.5, 1.02, -0.35], tall: [0.06, 0.77, 0.58, -0.3] },
    fan: [-0.24, 0.16, -0.02], haze: 1, stars: 0,
    light: { sky: ['#9db7dc', '#e2cfe0', '#ffb48a'], sun: ['#fff0dc', '#ffc9a0', '#ff9a72'], glow: '#ffe6d6' },
    dark: { sky: ['#0a1330', '#2c2350', '#8a3b3a'], sun: ['#ffe0c0', '#ffa776', '#ee6a5c'], glow: '#d9705c' },
  },
  night: {
    sun: { wide: [0.5, 1.4, 0.2], tall: [0.2, 1.4, 0.15] },
    feather: { wide: [0.36, 0.37, 0.76, 0], tall: [0, 0.27, 0.42, 0.1] },
    fan: [-0.03, 0.05, 0], haze: 0.35, stars: 1, isNight: true,
    light: { sky: ['#071016', '#0c1c24', '#17303a'], sun: ['#ffc9a4', '#ff9a68', '#e2502c'], glow: '#3a4a6a' },
  },
  /** The next morning. The feather lands on the tile and is the app icon. */
  light: {
    sun: { wide: [0.62, 0.86, 0.22], tall: [0.18, 0.5, 0.1] },
    feather: { wide: [0.34, 0.5, 0.56, 0], tall: [0, 0.29, 0.34, 0] },
    haze: 1, stars: 0, tile: 1,
    light: { sky: ['#c3c1f5', '#ecdcf6', '#ffd9d2'], sun: ['#fffaf4', '#ffe9da', '#ffcdbf'], glow: '#fff6f4' },
    dark: { sky: ['#100f2b', '#332a5c', '#7a4258'], sun: ['#ffe9d6', '#ffbfae', '#e88aa6'], glow: '#cf86b0' },
  },
};
moments.night.dark = moments.night.light;

/**
 * The openings of the other pages keep the light of a moment. Their words stand at the left, so the feather makes room.
 * scenes/sky.css puts the still picture in the same place, so nobody sees them change.
 */
const opening = (moment, wide, tall, fan = moment.fan) => ({ ...moment, fan, feather: { wide, tall } });
moments['page-day'] = opening(moments.day, [0.44, 0.42, 0.82, 0.5], [0.04, 0.24, 0.42, 0.5]);
moments['page-dusk'] = opening(moments.dusk, [0.44, 0.42, 0.82, -0.2], [0.04, 0.24, 0.42, -0.2]);
moments['page-night'] = opening(moments.night, [0.44, 0.42, 0.82, 0.12], [0.04, 0.24, 0.42, 0.12]);
