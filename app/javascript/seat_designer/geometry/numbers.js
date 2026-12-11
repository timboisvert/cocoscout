// The numbers every layout shares, and the two bits of arithmetic that
// differ between Ruby (where these layouts were first written) and
// JavaScript. spec/javascript/geometry.test.mjs holds these modules to the
// golden file of the Ruby layouts, to the unit.

export const PITCH = 30 // seat to seat, and row to row
export const HEAD = 30 // the strip across a section's top that carries its name
export const GUTTER = 26 // down a block of rows' left, for the row letters
export const GAP = 26 // between tables
export const SEAT = 22 // a seat's width
export const REACH = 15 // from a table's edge to the middle of a seat at it

export const SIDES = ["top", "right", "bottom", "left"]
export const SIDE_ANGLES = { top: -90, right: 0, bottom: 90, left: 180 }
export const SIDE_VECTORS = { top: [0, -1], right: [1, 0], bottom: [0, 1], left: [-1, 0] }

// Halves round away from zero (Ruby's Float#round), not toward +Infinity.
export function round(value) {
  return value < 0 ? -Math.round(-value) : Math.round(value)
}

// Whole-number division, as Ruby divides two integers.
export function div(a, b) {
  return Math.floor(a / b)
}

export function radians(degrees) {
  return degrees * Math.PI / 180
}
