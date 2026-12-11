import { PITCH, HEAD, GUTTER, round, div, radians } from "seat_designer/geometry/numbers"

// A seat's rank inside its row, for Best available: from the row's middle
// out ("center"), or from its first seat ("front").
export function rowRank(row, index, count, bestOrder) {
  if (bestOrder === "front") return row * 1000 + index
  return row * 1000 + round(Math.abs(index - (count - 1) / 2) * 2)
}

// Straight rows, top to bottom, each centered: `counts` is the seats in
// each row. Places are from the block's top left corner.
// => { width, height, seats: [{ row, index, dx, dy, rank }] }
// `pitch` is seat to seat and `rowPitch` row to row; `stagger` moves every
// other row over half a seat, so nobody sits right behind a head.
export function straightRows(counts, { bestOrder = "center", pitch = PITCH, rowPitch = PITCH, stagger = false } = {}) {
  const widest = counts.length ? Math.max(...counts) : 0
  const inner = Math.max(widest * pitch, 120)
  const center = GUTTER + div(inner, 2)
  const over = stagger && counts.length > 1 ? pitch / 2 : 0
  const seats = []
  counts.forEach((count, row) => {
    const offset = center - div((count - 1) * pitch, 2) + (row % 2 ? over : 0)
    for (let index = 0; index < count; index++) {
      seats.push({ row, index, dx: offset + index * pitch, dy: HEAD + row * rowPitch, rank: rowRank(row, index, count, bestOrder) })
    }
  })
  return { width: GUTTER + inner + 10 + over, height: HEAD + Math.max(counts.length - 1, 0) * rowPitch + 18, seats }
}

// How many degrees the front row of a curved block sweeps: a gentle curve,
// up to a half circle (180), up to a whole ring (360).
function swept(sweep) {
  return Math.min(Math.max(sweep, 10), 360)
}

// The radius of each row of a curved block, front first. The front row's
// seats are `pitch` apart along its curve. A whole ring keeps one seat's
// room open at the top, where the row's name is written and people walk in.
function radii(front, rows, { sweep, pitch, rowPitch }) {
  const degrees = swept(sweep)
  const first = degrees >= 360 ? Math.max((front + 1) * pitch / (2 * Math.PI), pitch * 1.5) : Math.max((front - 1) * pitch / radians(degrees), pitch * 1.5)
  return Array.from({ length: rows }, (_, row) => first + row * rowPitch)
}

// The seats in each row of a curved block when the rows behind take as many
// as fit at the front row's spacing: every row sweeps the same angle, so
// each one back is longer.
export function grownCounts(front, rows, { sweep = 90, pitch = PITCH, rowPitch = PITCH } = {}) {
  const degrees = swept(sweep)
  return radii(front, rows, { sweep, pitch, rowPitch }).map((radius, row) => {
    if (row === 0) return front
    return degrees >= 360 ? Math.floor(2 * Math.PI * radius / pitch) - 1 : Math.floor(radius * radians(degrees) / pitch) + 1
  })
}

// Rows curved around a middle above them, where a stage would be: the front
// row is the nearest, and every row sweeps the same angle, its seats spread
// evenly along it, seat 1 at the left. At 360 degrees the rows are rings,
// seat 1 just right of the opening at the top and the numbers going around.
// => what straightRows gives.
export function curvedRows(counts, { sweep = 90, bestOrder = "center", pitch = PITCH, rowPitch = PITCH } = {}) {
  const degrees = swept(sweep)
  const ring = degrees >= 360
  const each = radii(counts[0] || 1, counts.length, { sweep, pitch, rowPitch })
  const seats = []
  counts.forEach((count, row) => {
    for (let index = 0; index < count; index++) {
      const angle = ring ? -90 + (index + 1) * 360 / (count + 1) : count === 1 ? 90 : 90 + degrees / 2 - index * degrees / (count - 1)
      seats.push({ row, index, dx: each[row] * Math.cos(radians(angle)), dy: each[row] * Math.sin(radians(angle)), rank: rowRank(row, index, count, bestOrder) })
    }
  })
  if (!seats.length) return { width: GUTTER + 130, height: HEAD + 18, seats }
  // Into a frame: room for the name above and for the row letters at the side.
  const left = Math.min(...seats.map((seat) => seat.dx))
  const high = Math.min(...seats.map((seat) => seat.dy))
  const fix = (value) => Math.round(value * 1000) / 1000
  for (const seat of seats) { seat.dx = fix(seat.dx - left + 40); seat.dy = fix(seat.dy - high + HEAD + 4) }
  return { width: fix(Math.max(...seats.map((seat) => seat.dx)) + 40), height: fix(Math.max(...seats.map((seat) => seat.dy)) + 22), seats }
}
