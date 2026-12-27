/** Every distance, time and spring of the touch interface. The values come from Feel.swift in the app. */
export const Feel = {
  hold: 0.16,
  slop: 9,
  near: 46,
  furtherStart: 150,
  furtherSlack: 16,
  furtherLift: 76,
  pullBack: 22,
  backLine: 26,
  backSlack: 14,
  toast: 1.4,
  circle: 0.5,
  pageGap: 16,

  /** Springs as [response, damping]. */
  drop: [0.42, 0.72],
  key: [0.26, 0.72],
  follow: [0.16, 0.86],
  page: [0.44, 0.86],
  /** For people who prefer less motion. */
  calm: [0.16, 1],
};
