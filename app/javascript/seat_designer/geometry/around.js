// Rows of seats around a stage's edge (Tim, 2026-12-10, the Rouge Room:
// "the stage sticks out into the audience and then in a half circle the
// front row of seats is right around it"). The front row keeps one distance
// from the edge all the way along it; each row behind is one row farther
// out, so the rows wrap a corner or a curve the way the stage does.
import { PITCH, radians } from "seat_designer/geometry/numbers"
import { turn, tidy } from "seat_designer/geometry/transform"

export const NEAR = 24 // from the edge to the middle of a seat in the front row
const STEP = 3 // how finely an edge is walked, in chart units

// The edge an audience sits at, walked from the audience's left to its
// right, in the shape's own frame before it is turned (its top edge is its
// back): points, each with the way out from the edge. `reach` is "front"
// (only the front) or "sides" (the front and both sides; a circle, all the
// way around).
export function edge(label, reach = "sides") {
  const w = label.width
  const h = label.height
  const points = []
  const line = (x1, y1, x2, y2, nx, ny) => {
    const steps = Math.max(Math.ceil(Math.hypot(x2 - x1, y2 - y1) / STEP), 1)
    for (let i = 0; i <= steps; i++) points.push({ x: x1 + (x2 - x1) * i / steps, y: y1 + (y2 - y1) * i / steps, nx, ny })
  }
  // A corner: the way out swings around it.
  const corner = (x, y, from, to) => {
    for (let angle = from - 6; angle > to; angle -= 6) points.push({ x, y, nx: Math.cos(radians(angle)), ny: Math.sin(radians(angle)) })
  }
  // Part of an oval, from one angle to another (0 is its right, 90 its bottom).
  const arc = (cx, cy, a, b, from, to) => {
    const steps = Math.max(Math.ceil(Math.abs(from - to) / 2), 1)
    for (let i = 0; i <= steps; i++) {
      const t = radians(from + (to - from) * i / steps)
      const nx = b * Math.cos(t)
      const ny = a * Math.sin(t)
      const size = Math.hypot(nx, ny) || 1
      points.push({ x: cx + a * Math.cos(t), y: cy + b * Math.sin(t), nx: nx / size, ny: ny / size })
    }
  }
  const sides = reach === "sides"
  if (label.shape === "circle") {
    sides ? arc(w / 2, h / 2, w / 2, h / 2, 270, -90) : arc(w / 2, h / 2, w / 2, h / 2, 180, 0)
    return { points, closed: sides }
  }
  if (label.shape === "half") {
    arc(w / 2, 0, w / 2, h, 180, 0)
    return { points, closed: false }
  }
  if (label.shape === "rounded") {
    const deep = Math.min(h, w / 2)
    if (sides && h > deep) line(0, 0, 0, h - deep, -1, 0)
    arc(w / 2, h - deep, w / 2, deep, 180, 0)
    if (sides && h > deep) line(w, h - deep, w, 0, 1, 0)
    return { points, closed: false }
  }
  if (sides) { line(0, 0, 0, h, -1, 0); corner(0, h, 180, 90) }
  line(0, h, w, h, 0, 1)
  if (sides) { corner(w, h, 90, 0); line(w, h, w, 0, 1, 0) }
  return { points, closed: false }
}

// The line a row sits on: the edge, moved out by a distance. => { at(s), length, closed }
function track(label, reach, distance) {
  const { points, closed } = edge(label, reach)
  const line = points.map((point) => ({ x: point.x + point.nx * distance, y: point.y + point.ny * distance }))
  const far = [0]
  for (let i = 1; i < line.length; i++) far.push(far[i - 1] + Math.hypot(line[i].x - line[i - 1].x, line[i].y - line[i - 1].y))
  const length = far[far.length - 1]
  const at = (along) => {
    const s = Math.min(Math.max(along, 0), length)
    let i = 1
    while (i < far.length - 1 && far[i] < s) i++
    const span = far[i] - far[i - 1] || 1
    const part = (s - far[i - 1]) / span
    return { x: line[i - 1].x + (line[i].x - line[i - 1].x) * part, y: line[i - 1].y + (line[i].y - line[i - 1].y) * part }
  }
  return { at, length, closed }
}

const distance = (row, rowPitch) => NEAR + row * rowPitch

// How many seats fit in each row, front row first. A seat never sticks out
// past the end of the edge, and a whole circle keeps one seat's room open
// at its back, to walk in by.
export function aroundFits(label, rows, { reach = "sides", pitch = PITCH, rowPitch = PITCH } = {}) {
  return Array.from({ length: rows }, (_, row) => Math.max(Math.floor(track(label, reach, distance(row, rowPitch)).length / pitch), 1))
}

// The seats in each row: the front row has what was asked for (or what
// fits, if that is fewer), and with `grow` each row behind has the seats
// its longer line has room for.
export function aroundCounts(front, rows, label, { reach = "sides", pitch = PITCH, rowPitch = PITCH, grow = true } = {}) {
  const fits = aroundFits(label, rows, { reach, pitch, rowPitch })
  const lengths = fits.map((_, row) => track(label, reach, distance(row, rowPitch)).length)
  const first = Math.min(front, fits[0])
  return fits.map((fit, row) => Math.min(fit, grow ? first + Math.floor((lengths[row] - lengths[0]) / pitch) : first))
}

// Where every seat sits on the chart: [{ row, index, x, y }], rows from the
// front, seats from the audience's left, centered on the middle of the front.
// Too many seats for a row are put closer together to fit.
export function aroundRows(counts, label, { reach = "sides", pitch = PITCH, rowPitch = PITCH } = {}) {
  const cx = label.x + label.width / 2
  const cy = label.y + label.height / 2
  const seats = []
  counts.forEach((count, row) => {
    const line = track(label, reach, distance(row, rowPitch))
    const apart = count * pitch <= line.length ? pitch : line.length / count
    for (let index = 0; index < count; index++) {
      const place = line.at(line.length / 2 + (index - (count - 1) / 2) * apart)
      const [x, y] = turn(label.x + place.x, label.y + place.y, cx, cy, label.rotation || 0)
      seats.push({ row, index, x: tidy(x), y: tidy(y) })
    }
  })
  return seats
}
