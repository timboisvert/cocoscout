import { radians } from "seat_designer/geometry/numbers"

// To a thousandth of a unit: enough for any screen, and no long tails of
// digits in what is saved.
export function tidy(value) {
  return Math.round(value * 1000) / 1000
}

// A point turned clockwise (as the chart is drawn, y down) about a middle.
export function turn(x, y, cx, cy, degrees) {
  if (!degrees) return [x, y]
  const cos = Math.cos(radians(degrees))
  const sin = Math.sin(radians(degrees))
  return [tidy(cx + (x - cx) * cos - (y - cy) * sin), tidy(cy + (x - cx) * sin + (y - cy) * cos)]
}

// 0 up to 360.
export function wrap(degrees) {
  return ((degrees % 360) + 360) % 360
}

// The box around a frame turned about its middle.
export function turnedBox({ x, y, width, height }, degrees) {
  if (!degrees) return { x, y, width, height }
  const cos = Math.abs(Math.cos(radians(degrees)))
  const sin = Math.abs(Math.sin(radians(degrees)))
  const wide = width * cos + height * sin
  const tall = width * sin + height * cos
  return { x: x + width / 2 - wide / 2, y: y + height / 2 - tall / 2, width: wide, height: tall }
}

export function union(boxes) {
  const x = Math.min(...boxes.map((box) => box.x))
  const y = Math.min(...boxes.map((box) => box.y))
  return { x, y, width: Math.max(...boxes.map((box) => box.x + box.width)) - x, height: Math.max(...boxes.map((box) => box.y + box.height)) - y }
}
