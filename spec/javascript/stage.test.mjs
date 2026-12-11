// Stage shapes: rows of seats around a stage's edge, more kinds of shapes,
// and sizing a stage or a standing area by hand.
import test from "node:test"
import assert from "node:assert/strict"
import { edge, aroundFits, aroundCounts, aroundRows, NEAR } from "seat_designer/geometry/around"
import { build, profileOf, layoutOf, resize, grabOf, sizable, rowCounts, turnThing, words, CAPTION } from "seat_designer/build"

const near = (a, b, within = 0.01) => assert.ok(Math.abs(a - b) <= within, `${a} is not ${b}`)
const stage = (more = {}) => ({ key: "stage-1", kind: "stage", text: "Stage", x: 300, y: 120, width: 240, height: 180, rotation: 0, shape: null, ...more })
const closest = (seats) => {
  let least = Infinity
  seats.forEach((a, i) => seats.forEach((b, j) => { if (i < j) least = Math.min(least, Math.hypot(a.x - b.x, a.y - b.y)) }))
  return least
}

test("a rectangle's front is a straight line, and its front and sides go around both corners", () => {
  const front = edge(stage(), "front")
  assert.equal(front.closed, false)
  assert.ok(front.points.every((point) => point.y === 180 && point.ny === 1))
  const sides = edge(stage(), "sides").points
  assert.deepEqual([sides[0].x, sides[0].y, sides[0].nx], [0, 0, -1])
  assert.deepEqual([sides.at(-1).x, sides.at(-1).y, sides.at(-1).nx], [240, 0, 1])
  // 240 across at 30 a seat is 8; down a side, across, and up the other, more.
  assert.deepEqual(aroundFits(stage(), 2, { reach: "front" }), [8, 8])
  assert.deepEqual(aroundCounts(8, 3, stage(), { reach: "front" }), [8, 8, 8])
  assert.ok(aroundFits(stage(), 1, { reach: "sides" })[0] > 20)
})

test("the front row keeps one distance from a rounded front, and the rows behind are longer", () => {
  const rounded = stage({ shape: "rounded" })
  const counts = aroundCounts(99, 3, rounded, { reach: "sides" })
  assert.ok(counts[0] < counts[1] && counts[1] < counts[2], counts.join())
  const seats = aroundRows(counts, rounded, { reach: "sides" })
  assert.equal(seats.length, counts.reduce((sum, n) => sum + n, 0))
  // The middle seat of the front row is straight out from the middle of the front.
  const front = seats.filter((seat) => seat.row === 0)
  const middle = front[(front.length - 1) / 2] || front[front.length / 2]
  if (front.length % 2) { near(middle.x, 420); near(middle.y, 120 + 180 + NEAR, 0.5) }
  // Left and right of the middle mirror each other.
  front.forEach((seat, i) => { const twin = front[front.length - 1 - i]; near(seat.x - 420, 420 - twin.x, 0.05); near(seat.y, twin.y, 0.05) })
  // Seats never touch (a seat is 22 wide), and none sits past the stage's back.
  assert.ok(closest(seats) > 25, `${closest(seats)}`)
  assert.ok(seats.every((seat) => seat.y >= 120 + 10))
  // Fewer asked for than fit: that many, in the middle.
  assert.deepEqual(aroundCounts(5, 2, rounded, { reach: "sides", grow: false }), [5, 5])
})

test("a circle has seats all the way around, with room left at its back to walk in by", () => {
  const round = stage({ shape: "circle", width: 180, height: 180 })
  assert.equal(edge(round, "sides").closed, true)
  const [count] = aroundFits(round, 1, { reach: "sides" })
  const seats = aroundRows([count], round, { reach: "sides" })
  for (const seat of seats) near(Math.hypot(seat.x - 390, seat.y - 210), 90 + NEAR, 0.6)
  // The two seats either side of the back are farther apart than neighbors are.
  const gap = Math.hypot(seats[0].x - seats.at(-1).x, seats[0].y - seats.at(-1).y)
  assert.ok(gap > 40 && closest(seats) > 28, `${gap} ${closest(seats)}`)
  // Its front only: the lower half.
  assert.ok(aroundRows(aroundFits(round, 1, { reach: "front" }), round, { reach: "front" }).every((seat) => seat.y >= 210 - 1))
})

test("rows are set out around the stage where it is, turned with it, and say what they went around", () => {
  const doc = { labels: [stage({ shape: "half", rotation: 90 })], sections: [] }
  const profile = { kind: "rows", name: "Ringside", rows: 2, perRow: 99, shape: "around", around: "stage-1", reach: "sides" }
  const rows = build(profile, { x: 0, y: 0, doc })
  assert.equal(rows.arrangement.free, true)
  assert.equal(rows.rotation, 0)
  assert.deepEqual([rows.arrangement.profile.shape, rows.arrangement.profile.around], ["around", "stage-1"])
  // A quarter turn clockwise: the stage's front faces left and its back is the line x = 510, so no seat is right of that.
  assert.ok(rows.seats.every((seat) => seat.x < 510 + 1) && rows.seats.some((seat) => seat.x < 300), "seats are on the side the front faces")
  assert.ok(rows.seats.every((seat) => seat.x >= rows.x && seat.x <= rows.x + rows.width && seat.y >= rows.y && seat.y <= rows.y + rows.height))
  assert.equal(words(profile, doc), `${rows.seats.length} seats in 2 rows`)
  assert.deepEqual(rowCounts(rows.arrangement.profile, doc), [rows.seats.filter((seat) => seat.row === "A").length, rows.seats.filter((seat) => seat.row === "B").length])

  // Changed with the same layout: the same profile, so nothing is set out again.
  assert.equal(layoutOf(profileOf("section", rows)), layoutOf({ ...profileOf("section", rows), name: "Front" }))
  // Seats keep their keys when the block is set out again with one more row.
  const more = build({ ...profileOf("section", rows), rows: 3 }, { prior: rows, doc })
  assert.equal(more.key, rows.key)
  assert.deepEqual(more.seats.filter((seat) => seat.row === "A").map((seat) => seat.key), rows.seats.filter((seat) => seat.row === "A").map((seat) => seat.key))
  // The stage is gone: straight rows, and the profile says so.
  const without = build(profileOf("section", rows), { x: 60, y: 60, doc: { labels: [], sections: [] } })
  assert.equal(without.arrangement.profile.shape, "straight")
  assert.ok(without.seats.length > 0)
})

test("a stage is sized by an edge or a corner, to the half square, and never to nothing", () => {
  const thing = stage()
  const from = { ...thing }
  assert.equal(sizable("label", thing), true)
  assert.equal(sizable("section", { kind: "rows" }), false)
  assert.equal(sizable("section", { kind: "standing" }), true)
  resize("label", thing, from, "e", { x: 607, y: 0 })
  assert.deepEqual([thing.x, thing.y, thing.width, thing.height], [300, 120, 300, 180])
  resize("label", thing, from, "nw", { x: 268, y: 95 })
  assert.deepEqual([thing.x, thing.y, thing.width, thing.height], [270, 90, 270, 210])
  resize("label", thing, from, "w", { x: 5000, y: 0 })
  assert.deepEqual([thing.x, thing.width], [525, 15])
  // Taken hold of a little off the edge: the edge does not jump.
  const grab = grabOf("label", from, "s", { x: 400, y: 308 })
  assert.deepEqual(grab, { x: 0, y: 8 })
  resize("label", thing, from, "s", { x: 400, y: 308 }, 15, grab)
  assert.deepEqual([thing.x, thing.y, thing.width, thing.height], [300, 120, 240, 180])
  // The profile reads the new size back, in half squares.
  resize("label", thing, from, "se", { x: 555, y: 315 })
  assert.deepEqual([profileOf("label", thing).wide, profileOf("label", thing).deep], [8.5, 6.5])
})

test("a turned stage keeps its opposite edge where it is on the chart", () => {
  const thing = stage()
  turnThing("label", thing, 90)
  const from = { ...thing }
  // Its left edge (now its top, on the chart) stays; its right edge is dragged down.
  const top = from.y + from.height / 2 - from.width / 2
  resize("label", thing, from, "e", { x: 420, y: top + 240 + 45 }, 15)
  assert.equal(thing.width, 285)
  assert.equal(thing.height, 180)
  near(thing.y + thing.height / 2 - thing.width / 2, top)
  near(thing.x + thing.width / 2, 420)
})

test("a standing area is sized under its name, and new kinds of shapes start at their usual sizes", () => {
  const area = build({ kind: "standing", name: "Floor", capacity: 80 }, { x: 60, y: 60 })
  const from = { x: area.x, y: area.y, width: area.width, height: area.height, rotation: 0 }
  // Its floor's top edge lands on the grid (105); its name stays over it.
  resize("section", area, from, "n", { x: 0, y: 60 + CAPTION + 32 })
  assert.deepEqual([area.x, area.y, area.width, area.height], [60, 105 - CAPTION, 270, 63 + CAPTION])
  assert.deepEqual([profileOf("section", area).wide, profileOf("section", area).deep], [9, 2])

  const pillar = build({ kind: "pillar" })
  assert.deepEqual([pillar.kind, pillar.shape, pillar.width, pillar.height], ["pillar", "circle", 30, 30])
  const wall = build({ kind: "wall" })
  assert.deepEqual([wall.width, wall.height], [300, 15])
  assert.equal(build({ kind: "words", text: "  Coat   check " }).text, "Coat check")
  assert.equal(build({ kind: "throne" }).kind, "bar")
})
