// Curves, arcs, turning, and work by hand: what the designer can draw that
// a few numbers can't lay out again.
import test from "node:test"
import assert from "node:assert/strict"
import { curvedRows, grownCounts, straightRows } from "seat_designer/geometry/rows"
import { arrangeTables, tableGrid, tableTop, seatOffsets, usualSides } from "seat_designer/geometry/tables"
import { rowNames } from "seat_designer/geometry/names"
import { turn, turnedBox } from "seat_designer/geometry/transform"
import { build, profileOf, seatRows, move, turnThing, addChair, reframe, tableSeats, handWork, layoutOf, frame, box, rowCounts, sweepWords } from "seat_designer/build"

const near = (a, b, within = 0.01) => assert.ok(Math.abs(a - b) <= within, `${a} is not ${b}`)
const apart = (a, b) => Math.hypot(a.x - b.x, a.y - b.y)

test("row names can leave out I and O and can run from the back", () => {
  assert.deepEqual(rowNames(10, { first: "G", skip: true }), ["G", "H", "J", "K", "L", "M", "N", "P", "Q", "R"])
  assert.deepEqual(rowNames(3, { first: "A", fromBack: true }), ["C", "B", "A"])
  assert.deepEqual(rowNames(3, { first: "9", skip: true }), ["9", "10", "11"])
})

test("straight rows can be spaced out and moved over, and are unchanged otherwise", () => {
  assert.deepEqual(straightRows([4, 4], {}), straightRows([4, 4], { pitch: 30, rowPitch: 30, stagger: false }))
  const roomy = straightRows([4, 4], { pitch: 36, rowPitch: 40, stagger: true })
  assert.equal(roomy.seats[1].dx - roomy.seats[0].dx, 36)
  assert.equal(roomy.seats[4].dy - roomy.seats[0].dy, 40)
  assert.equal(roomy.seats[4].dx - roomy.seats[0].dx, 18)
})

test("curved rows keep their seats a seat apart along the front row, and every row sweeps the same angle", () => {
  const layout = curvedRows([10, 10, 10], { sweep: 90 })
  const row = (n) => layout.seats.filter((seat) => seat.row === n).map((seat) => ({ x: seat.dx, y: seat.dy }))
  // Along a 90 degree arc, 30 apart, neighbors are a hair under 30 apart in a straight line.
  for (let i = 1; i < 10; i++) near(apart(row(0)[i], row(0)[i - 1]), 29.96, 0.05)
  // Seat 1 is at the left, the middle of the row is the lowest (farthest from the stage above).
  assert.ok(row(0)[0].x < row(0)[9].x)
  assert.ok(row(0)[4].y > row(0)[0].y)
  // The rows behind are 30 farther out, measured at the ends.
  near(apart(row(1)[0], row(0)[0]), 30)
  near(apart(row(2)[9], row(1)[9]), 30)
  assert.ok(layout.seats.every((seat) => seat.dx >= 11 && seat.dy >= 11 && seat.dx <= layout.width - 11 && seat.dy <= layout.height - 11), "every seat is inside the frame")
})

test("rows farther back get the seats that fit, and a whole ring closes", () => {
  assert.deepEqual(grownCounts(10, 3, { sweep: 90 }), [10, 11, 13])
  assert.deepEqual(grownCounts(12, 2, { sweep: 360 }), [12, 18])
  // A ring leaves one seat's room open at the top, for the row's name and the way in.
  const ring = curvedRows([12], { sweep: 360 }).seats
  const gaps = ring.map((seat, i) => apart({ x: seat.dx, y: seat.dy }, { x: ring[(i + 1) % 12].dx, y: ring[(i + 1) % 12].dy }))
  for (const gap of gaps.slice(0, 11)) near(gap, gaps[0], 0.01)
  assert.ok(gaps[11] > gaps[0] * 1.8, "the opening is two seats wide, middle to middle")
  near(ring[0].dy, ring[11].dy, 0.01)
  assert.ok(ring[0].dx > ring[11].dx, "seat 1 is right of the opening")
  assert.equal(sweepWords(360), "A whole ring")
  assert.equal(sweepWords(180), "A half circle")
})

test("a half round table has its chairs around its curve, and a booth on three sides", () => {
  const top = tableTop(4, "half", ["bottom"])
  assert.equal(top.width, 2 * top.height)
  const chairs = seatOffsets(4, "half", ["bottom"], top.width, top.height)
  // All four are the same distance from the middle of the flat side, below it.
  for (const [dx, dy] of chairs) { near(Math.hypot(dx, dy + top.height / 2), top.width / 2 + 15, 1); assert.ok(dy + top.height / 2 > 0) }
  assert.ok(chairs[0][0] < chairs[3][0], "left to right")

  assert.deepEqual(usualSides("booth"), ["top", "right", "left"])
  const booth = tableTop(4, "booth", usualSides("booth"))
  const seats = seatOffsets(4, "booth", usualSides("booth"), booth.width, booth.height)
  assert.equal(seats.filter(([, dy]) => dy < 0).length, 2, "two along the back")
  assert.equal(seats.filter(([, dy]) => dy === 0).length, 2, "one at each end")
  assert.equal(seats.filter(([, dy]) => dy > 0).length, 0, "none on the open side")
})

test("a plain grid of tables is the old grid, and one line is one row", () => {
  const grid = arrangeTables([4, 4, 4, 4], { shape: "round", perRow: 2 })
  const old = tableGrid([4, 4, 4, 4], { shape: "round", sides: null, perRow: 2 })
  assert.deepEqual(grid.seats, old.seats)
  assert.ok(grid.tops.every((top) => top.rotation === 0))
  const line = arrangeTables([2, 2, 2], { arrangement: "line", perRow: 1 })
  assert.equal(new Set(line.tops.map((top) => top.cy)).size, 1)
})

test("tables on an arc are evenly spread, face the middle, and never touch", () => {
  const layout = arrangeTables(Array(5).fill(2), { shape: "round", sides: ["bottom"], arrangement: "arc", sweep: 120 })
  const tops = layout.tops
  // The middle table is the lowest and is not turned; the ends are turned toward the middle.
  assert.equal(tops[2].rotation, 0)
  assert.equal(tops[0].rotation, 60)
  assert.equal(tops[4].rotation, 300)
  assert.ok(tops[2].cy > tops[0].cy)
  near(tops[0].cy, tops[4].cy)
  for (let i = 1; i < 5; i++) assert.ok(apart({ x: tops[i].cx, y: tops[i].cy }, { x: tops[i - 1].cx, y: tops[i - 1].cy }) > tops[0].width + 44, "room for chairs between tables")
  // Chairs on the "bottom" are the far side from the arc's middle, which is above the middle table.
  const center = { x: tops[2].cx, y: tops[2].cy - apart({ x: tops[2].cx, y: tops[2].cy }, { x: tops[0].cx, y: tops[0].cy }) }
  for (const seat of layout.seats) {
    const top = tops[seat.table]
    assert.ok(seat.dy > top.cy - 1 || seat.table !== 2, "the middle table's chairs are below it")
  }
  assert.ok(center.y < tops[2].cy)
  assert.ok(layout.seats.every((seat) => seat.dx >= 11 && seat.dy >= 11 && seat.dx <= layout.width - 11 && seat.dy <= layout.height - 11), "every chair is inside the frame")

  const still = arrangeTables(Array(5).fill(2), { arrangement: "arc", face: false })
  assert.ok(still.tops.every((top) => top.rotation === 0))
})

test("tables in a circle are the same distance from its middle", () => {
  const layout = arrangeTables(Array(8).fill(4), { arrangement: "circle" })
  const cx = layout.tops.reduce((sum, top) => sum + top.cx, 0) / 8
  const cy = layout.tops.reduce((sum, top) => sum + top.cy, 0) / 8
  const radius = apart({ x: layout.tops[0].cx, y: layout.tops[0].cy }, { x: cx, y: cy })
  for (const top of layout.tops) near(apart({ x: top.cx, y: top.cy }, { x: cx, y: cy }), radius, 0.01)
  const half = arrangeTables(Array(5).fill(2), { arrangement: "half" })
  near(half.tops[0].cy, half.tops[4].cy)
  assert.equal(half.tops[0].rotation, 90)
})

test("a point turns clockwise as the chart is drawn, and a turned frame takes more room", () => {
  assert.deepEqual(turn(10, 0, 0, 0, 90), [0, 10])
  assert.deepEqual(turn(5, 5, 5, 5, 37), [5, 5])
  const area = turnedBox({ x: 0, y: 0, width: 100, height: 20 }, 90)
  near(area.width, 20); near(area.height, 100); near(area.x, 40); near(area.y, -40)
})

test("a curved block keeps what was chosen, says it is free, and puts the front row first", () => {
  const profile = { kind: "rows", name: "Thrust", rows: 3, perRow: 8, shape: "curved", sweep: 180, grow: true, firstRow: "A", fromBack: true, skip: true }
  const section = build(profile, { x: 90, y: 90 })
  assert.equal(section.arrangement.free, true)
  assert.deepEqual(section.numbering.front, ["C", "B", "A"])
  assert.deepEqual(seatRows(section).map(([row, seats]) => [row, seats.length]), [["C", 8], ["B", 11], ["A", 14]])
  assert.deepEqual(rowCounts(profileOf("section", section)), [8, 11, 14])
  assert.equal(profileOf("section", section).sweep, 180)
  // Changing it keeps each seat's key by where it sits.
  section.seats.find((seat) => seat.row === "C" && seat.number === 1).kind = "wheelchair"
  const again = build({ ...profileOf("section", section), sweep: 120 }, { x: 90, y: 90, prior: section })
  assert.equal(again.seats.find((seat) => seat.row === "C" && seat.number === 1).kind, "wheelchair")
  assert.equal(again.seats.find((seat) => seat.row === "C" && seat.number === 1).key, section.seats.find((seat) => seat.row === "C" && seat.number === 1).key)
})

test("each row can have its own count, and seats can be numbered from the right", () => {
  const section = build({ kind: "rows", ownCounts: true, counts: "4, 6 8", rightToLeft: true, firstNumber: 101 })
  assert.deepEqual(seatRows(section).map(([, seats]) => seats.length), [4, 6, 8])
  const front = section.seats.filter((seat) => seat.row === "A")
  assert.equal(front.reduce((left, seat) => (seat.x < left.x ? seat : left)).number, 104)
  // Read left to right, as the seats sit, whichever way they are numbered.
  assert.deepEqual(seatRows(section)[0][1].map((seat) => seat.number), [104, 103, 102, 101])
})

test("turning a section takes its seats and tables around its middle, and four quarter turns bring it home", () => {
  const section = build({ kind: "tables", count: 2, seats: 2, shape: "long", perRow: 2 }, { x: 60, y: 60 })
  const was = JSON.parse(JSON.stringify(section))
  turnThing("section", section, 90)
  assert.equal(section.rotation, 90)
  assert.equal(section.tables[0].rotation, 90)
  assert.deepEqual([section.x, section.y, section.width, section.height], [was.x, was.y, was.width, was.height], "the frame is the one before turning")
  near(section.tables[1].x, section.tables[0].x)
  assert.ok(section.tables[1].y > section.tables[0].y, "side by side becomes one over the other")
  assert.ok(box("section", section).width < box("section", was).width)
  for (let i = 0; i < 3; i++) turnThing("section", section, 90)
  section.seats.forEach((seat, i) => { near(seat.x, was.seats[i].x); near(seat.y, was.seats[i].y) })
  assert.equal(section.rotation, 0)
  // Changed after turning, it stays turned.
  turnThing("section", section, 45)
  const more = build({ ...profileOf("section", section), count: 3 }, { x: section.x, y: section.y, prior: section })
  assert.equal(more.rotation, 45)
  assert.equal(more.tables[0].rotation, 45)
})

test("one table moved or turned by hand takes its chairs, and the section's frame grows to hold it", () => {
  const section = build({ kind: "tables", count: 4, seats: 4, perRow: 2 }, { x: 60, y: 60 })
  assert.equal(handWork(section), false)
  const table = section.tables[3]
  const chair = tableSeats(section, table)[0]
  const from = { dx: chair.x - table.x, dy: chair.y - table.y }
  move("table", table, 300, 15, section)
  assert.deepEqual({ dx: chair.x - table.x, dy: chair.y - table.y }, from)
  assert.equal(table.hand, true)
  assert.equal(handWork(section), true)
  assert.equal(section.arrangement.free, true)
  const own = frame("section", section)
  for (const seat of section.seats) assert.ok(seat.x - 11 >= own.x && seat.x + 11 <= own.x + own.width && seat.y - 11 >= own.y && seat.y + 11 <= own.y + own.height)
  // Seats of the other tables did not move.
  const fresh = build({ kind: "tables", count: 4, seats: 4, perRow: 2 }, { x: 60, y: 60 })
  assert.deepEqual(tableSeats(section, section.tables[0]).map((seat) => [seat.x, seat.y]), tableSeats(fresh, fresh.tables[0]).map((seat) => [seat.x, seat.y]))

  turnThing("table", table, 90, section)
  near(chair.x - table.x, -from.dy); near(chair.y - table.y, from.dx)
  assert.equal(table.rotation, 90)
})

test("a chair can be added to one table and moved by itself", () => {
  const section = build({ kind: "tables", count: 2, seats: 2, shape: "round", sides: ["bottom"], perRow: 2 }, { x: 60, y: 60 })
  const table = section.tables[0]
  const added = addChair(section, table)
  assert.equal(added.number, 3)
  assert.equal(tableSeats(section, table).length, 3)
  assert.ok(tableSeats(section, table).every((seat) => seat.y > table.y), "still only below")
  assert.equal(new Set(tableSeats(section, table).map((seat) => `${seat.x},${seat.y}`)).size, 3)
  move("seat", added, 40, 0, section)
  assert.equal(added.hand, true)
  // A new name alone is not a new layout; one more table is.
  const profile = profileOf("section", section)
  assert.equal(layoutOf({ ...profile, name: "Front" }), layoutOf(profile))
  assert.notEqual(layoutOf({ ...profile, count: 3 }), layoutOf(profile))
  // Removing a chair and framing again leaves the rest where they are.
  const kept = section.seats.filter((seat) => seat !== added).map((seat) => [seat.x, seat.y])
  section.seats = section.seats.filter((seat) => seat !== added)
  reframe(section)
  assert.deepEqual(section.seats.map((seat) => [seat.x, seat.y]), kept)
})
