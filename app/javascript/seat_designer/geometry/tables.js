import { HEAD, GAP, SEAT, REACH, SIDES, SIDE_ANGLES, SIDE_VECTORS, round, div, radians } from "seat_designer/geometry/numbers"

// A stretch of a round table's edge reaches this far past its ends into a
// side with no seats, so one side alone seats a party without the table
// growing to fit them.
const SPILL = 30

// The sides of a table that have seats: the ones chosen, else the shape's
// usual (all the way around; a long table's two long sides).
export function usualSides(shape) {
  if (shape === "long") return ["top", "bottom"]
  if (shape === "booth") return ["top", "right", "left"]
  if (shape === "half") return ["bottom"]
  return SIDES
}

// A half round table has its chairs around its curve, whatever is chosen,
// and a booth always has a side left open to get in by.
export function seatSides(shape, chosen) {
  if (shape === "half") return ["bottom"]
  const sides = SIDES.filter((side) => (chosen || []).includes(side))
  if (shape === "booth" && sides.length === SIDES.length) return usualSides(shape)
  return sides.length ? sides : usualSides(shape)
}

// How far out the chairs of a half round table of `count` sit from the
// middle of its flat side.
function halfRing(count) {
  return Math.max(Math.ceil(count * 26 / Math.PI), 30)
}

// A long table with seats only on its left and right stands upright.
function upright(sides) {
  return !sides.includes("top") && !sides.includes("bottom")
}

function longSides(sides) {
  return upright(sides) ? sides : sides.filter((side) => side === "top" || side === "bottom")
}

// A long table's seats by side: one at each end that has seats (leaving at
// least one for the long sides), the rest split between the long sides.
function longCounts(count, sides) {
  const long = longSides(sides)
  const ends = sides.filter((side) => !long.includes(side)).slice(0, Math.max(count - 1, 0))
  const rest = count - ends.length
  const first = Math.ceil(rest / long.length)
  const counts = {}
  for (const side of ends) counts[side] = 1
  long.forEach((side, i) => { counts[side] = i === 0 ? first : rest - first })
  return counts
}

// The stretches of a round table's edge that have seats: [start, span] in
// degrees, clockwise from the top.
function roundRuns(sides) {
  if (sides.length === SIDES.length) return [[-90, 360]]
  const before = (side) => SIDES[(SIDES.indexOf(side) + SIDES.length - 1) % SIDES.length]
  return sides.filter((side) => !sides.includes(before(side))).map((side) => {
    let length = 1
    while (sides.includes(SIDES[(SIDES.indexOf(side) + length) % SIDES.length])) length++
    return [SIDE_ANGLES[side] - 45 - SPILL, 90 * length + 2 * SPILL]
  })
}

function roundAngles(count, sides) {
  if (sides.length === SIDES.length) return Array.from({ length: count }, (_, i) => 2 * Math.PI * i / count - Math.PI / 2)
  const runs = roundRuns(sides)
  const total = runs.reduce((sum, [, span]) => sum + span, 0)
  const shares = runs.map(([, span]) => count * span / total)
  const seats = shares.map(Math.floor)
  const short = count - seats.reduce((sum, n) => sum + n, 0)
  shares.map((_, i) => i).sort((a, b) => (seats[a] - shares[a]) - (seats[b] - shares[b]) || a - b).slice(0, short).forEach((i) => { seats[i] += 1 })
  return runs.flatMap(([start, span], r) => Array.from({ length: seats[r] }, (_, i) => radians(start + span * (i + 0.5) / seats[r])))
}

// A table top big enough for `count` seats on the sides that have them.
// => { width, height, reachX, reachY }: the top's size, and how far a
// seat's middle sits from the table's middle, across and down.
export function tableTop(count, shape, sides) {
  if (shape === "square") {
    const side = Math.max(Math.ceil(count / sides.length) * 26, 44)
    return { width: side, height: side, reachX: div(side, 2) + REACH, reachY: div(side, 2) + REACH }
  }
  if (shape === "half") {
    const ring = halfRing(count)
    const radius = ring - REACH
    return { width: 2 * radius, height: radius, reachX: ring, reachY: div(radius, 2) + REACH }
  }
  if (shape === "long" || shape === "booth") {
    const counts = longCounts(count, sides)
    const length = Math.max(Math.max(...longSides(sides).map((side) => counts[side] || 0)) * 26, 52)
    if (upright(sides)) return { width: 34, height: length, reachX: 17 + REACH, reachY: div(length, 2) }
    const ends = sides.includes("left") || sides.includes("right")
    return { width: length, height: 34, reachX: div(length, 2) + (ends ? REACH : 0), reachY: 17 + REACH }
  }
  const around = radians(roundRuns(sides).reduce((sum, [, span]) => sum + span, 0))
  const ring = Math.max(Math.ceil(count * 26 / around) + 4, 34)
  return { width: 2 * (ring - REACH), height: 2 * (ring - REACH), reachX: ring, reachY: ring }
}

// Where each of a table's seats sits, from the table's middle: around the
// sides that have seats, clockwise from the top. => [[dx, dy], ...]
export function seatOffsets(count, shape, sides, width, height) {
  if (shape === "square") {
    const perSide = Math.ceil(count / sides.length)
    return Array.from({ length: count }, (_, i) => {
      const s = div(i, perSide)
      const [ax, ay] = SIDE_VECTORS[sides[s]]
      const onSide = Math.min(count - s * perSide, perSide)
      const along = round(width * ((i % perSide) + 0.5) / onSide - width / 2)
      return ax === 0 ? [along, ay * (div(height, 2) + REACH)] : [ax * (div(width, 2) + REACH), along]
    })
  }
  if (shape === "half") {
    // Around the curve, left to right; the flat side is the table's top.
    const ring = halfRing(count)
    return Array.from({ length: count }, (_, i) => {
      const angle = radians(180 - (i + 0.5) * 180 / count)
      return [round(ring * Math.cos(angle)), round(ring * Math.sin(angle) - height / 2)]
    })
  }
  if (shape === "long" || shape === "booth") {
    const counts = longCounts(count, sides)
    const stands = upright(sides)
    return sides.flatMap((side) => {
      const onSide = counts[side] || 0
      const [ax, ay] = SIDE_VECTORS[side]
      return Array.from({ length: onSide }, (_, i) => {
        if (ax === 0) return [round(width * (i + 0.5) / onSide - width / 2), ay * (div(height, 2) + REACH)]
        return [ax * (div(width, 2) + REACH), stands ? round(height * (i + 0.5) / onSide - height / 2) : 0]
      })
    })
  }
  const ring = div(width, 2) + REACH
  return roundAngles(count, sides).map((angle) => [round(ring * Math.cos(angle)), round(ring * Math.sin(angle))])
}

// Tables in rows across a block, `perRow` to a row; every table gets the
// room the biggest one needs. `counts` is the seats at each table. Places
// are from the block's top left corner.
// => { width, height, tops: [{ table, cx, cy, width, height }], seats: [{ table, index, dx, dy, rank }] }
export function tableGrid(counts, { shape = "round", sides = null, perRow = 4 } = {}) {
  const around = seatSides(shape, sides)
  const most = Math.min(Math.max(counts.length ? Math.max(...counts) : 0, 1), 60)
  const top = tableTop(most, shape, around)
  const cellW = 2 * top.reachX + SEAT + GAP
  const cellH = 2 * top.reachY + SEAT + GAP
  const across = Math.min(perRow, Math.max(counts.length, 1))
  const tops = []
  const seats = []
  counts.forEach((count, table) => {
    const cx = (table % perRow) * cellW + div(cellW, 2)
    const cy = HEAD + div(table, perRow) * cellH + div(cellH, 2) - div(GAP, 2)
    tops.push({ table, cx, cy, width: top.width, height: top.height })
    seatOffsets(count, shape, around, top.width, top.height).forEach(([dx, dy], index) => {
      seats.push({ table, index, dx: cx + dx, dy: cy + dy, rank: table * 100 + index })
    })
  })
  const lines = div(counts.length + perRow - 1, perRow)
  return { width: across * cellW, height: HEAD + Math.max(lines, 1) * cellH - div(GAP, 2), tops, seats }
}

// Tables set out in a room: in rows (a grid, or every other row moved over
// half a table), in one line, or around a middle (an arc, a half circle, a
// whole circle), where each table can be turned to face the middle, so that
// chairs "below" a table are the ones farthest from the stage. An arc opens
// upward: its middle is above it, where a stage would be.
// => what tableGrid gives, each top with the degrees it is turned.
export function arrangeTables(counts, { shape = "round", sides = null, arrangement = "grid", perRow = 4, stagger = false, sweep = 120, face = true } = {}) {
  if (arrangement === "line") return unturned(tableGrid(counts, { shape, sides, perRow: Math.max(counts.length, 1) }))
  if (arrangement === "grid" && !stagger) return unturned(tableGrid(counts, { shape, sides, perRow }))

  const around = seatSides(shape, sides)
  const most = Math.min(Math.max(counts.length ? Math.max(...counts) : 0, 1), 60)
  const top = tableTop(most, shape, around)
  const cellW = 2 * top.reachX + SEAT + GAP
  const cellH = 2 * top.reachY + SEAT + GAP
  const n = counts.length
  let middles
  if (arrangement === "grid") {
    middles = counts.map((_, i) => ({ x: (i % perRow) * cellW + (div(i, perRow) % 2 ? cellW / 2 : 0), y: div(i, perRow) * cellH, turn: 0 }))
  } else {
    const whole = arrangement === "circle"
    const degrees = whole ? 360 : arrangement === "half" ? 180 : Math.min(Math.max(sweep, 20), 300)
    // From one table's middle to the next, along the curve: the room a
    // table and its chairs take side to side, and a gap to walk through.
    // (A table that is not turned to the middle can have any side to it.)
    const chairs = seatOffsets(most, shape, around, top.width, top.height)
    const across = Math.max(top.width / 2, ...chairs.map(([dx]) => Math.abs(dx) + SEAT / 2))
    const deep = Math.max(top.height / 2, ...chairs.map(([, dy]) => Math.abs(dy) + SEAT / 2))
    const step = 2 * (face ? across : Math.max(across, deep)) + GAP
    const radius = whole ? Math.max(n * step / (2 * Math.PI), step * 0.8) : Math.max((n - 1) * step / radians(degrees), step * 0.8)
    middles = counts.map((_, i) => {
      const angle = whole ? -90 + i * 360 / n : n === 1 ? 90 : 90 + degrees / 2 - i * degrees / (n - 1)
      return { x: radius * Math.cos(radians(angle)), y: radius * Math.sin(radians(angle)), turn: face ? wrapTurn(angle - 90) : 0 }
    })
  }

  const tops = []
  const seats = []
  counts.forEach((count, table) => {
    const { x, y, turn } = middles[table]
    tops.push({ table, cx: x, cy: y, width: top.width, height: top.height, rotation: turn })
    seatOffsets(count, shape, around, top.width, top.height).forEach(([dx, dy], index) => {
      const cos = Math.cos(radians(turn)), sin = Math.sin(radians(turn))
      seats.push({ table, index, dx: x + dx * cos - dy * sin, dy: y + dx * sin + dy * cos, rank: table * 100 + index })
    })
  })
  // Set the whole group in a frame: room for the name above, half a gap around.
  const reach = Math.hypot(top.reachX, top.reachY) + SEAT / 2
  const left = Math.min(...tops.map((one) => one.cx - reach), ...seats.map((one) => one.dx - SEAT / 2))
  const right = Math.max(...tops.map((one) => one.cx + reach), ...seats.map((one) => one.dx + SEAT / 2))
  const high = Math.min(...tops.map((one) => one.cy - reach), ...seats.map((one) => one.dy - SEAT / 2))
  const low = Math.max(...tops.map((one) => one.cy + reach), ...seats.map((one) => one.dy + SEAT / 2))
  const fix = (value) => Math.round(value * 1000) / 1000
  for (const one of tops) { one.cx = fix(one.cx - left + GAP / 2); one.cy = fix(one.cy - high + HEAD) }
  for (const one of seats) { one.dx = fix(one.dx - left + GAP / 2); one.dy = fix(one.dy - high + HEAD) }
  return { width: fix(right - left + GAP), height: fix(HEAD + low - high + GAP / 2), tops, seats }
}

function unturned(layout) {
  for (const top of layout.tops) top.rotation = 0
  return layout
}

function wrapTurn(degrees) {
  return Math.round((((degrees % 360) + 360) % 360) * 1000) / 1000
}

// One table by itself, for adding a chair to it: where each of `count`
// chairs sits from its middle, the table turned `rotation` degrees.
export function chairsAround(count, shape, sides, width, height, rotation = 0) {
  const cos = Math.cos(radians(rotation)), sin = Math.sin(radians(rotation))
  return seatOffsets(count, shape, seatSides(shape, sides), width, height).map(([dx, dy]) => [dx * cos - dy * sin, dx * sin + dy * cos])
}
