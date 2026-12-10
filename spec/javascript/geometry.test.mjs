// The designer's layout maths gives exactly what the Ruby layouts gave
// (spec/fixtures/files/seat_layouts.json, written by
// spec/support/seat_layout_golden.rb), so a chart drawn before the designer
// does not shift the first time it is laid out again.
import test from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { straightRows } from "seat_designer/geometry/rows"
import { tableGrid } from "seat_designer/geometry/tables"
import { nameAt, byName } from "seat_designer/geometry/names"
import { round } from "seat_designer/geometry/numbers"

const golden = JSON.parse(readFileSync(new URL("../fixtures/files/seat_layouts.json", import.meta.url)))

test("straight rows match the golden file", () => {
  assert.ok(golden.rows.length > 20)
  for (const layout of golden.rows) {
    const mine = straightRows(layout.counts, { bestOrder: layout.best_order })
    const words = `${layout.best_order} ${JSON.stringify(layout.counts)}`
    assert.deepEqual([mine.width, mine.height], layout.size, words)
    assert.deepEqual(mine.seats.map((s) => [s.row, s.index, s.dx, s.dy, s.rank]), layout.places, words)
  }
})

test("tables match the golden file: every shape, every choice of sides, 1 to 12 seats", () => {
  assert.ok(golden.tables.length > 500)
  for (const layout of golden.tables) {
    const mine = tableGrid(layout.counts, { shape: layout.shape, sides: layout.sides, perRow: layout.per_row })
    const words = `${layout.shape} ${JSON.stringify(layout.sides)} ${JSON.stringify(layout.counts)} across ${layout.per_row}`
    assert.deepEqual([mine.width, mine.height], layout.size, words)
    assert.deepEqual(mine.tops.map((t) => [t.cx, t.cy, t.width, t.height]), layout.tops.map((t) => [t.cx, t.cy, t.width, t.height]), words)
    assert.deepEqual(mine.seats.map((s) => [s.table, s.index, s.dx, s.dy, s.rank]), layout.places, words)
  }
})

test("names count on from the first: letters, then two letters; a number counts up", () => {
  assert.deepEqual([0, 1, 25, 26, 27, 52].map((n) => nameAt("A", n)), ["A", "B", "Z", "AA", "AB", "BA"])
  assert.deepEqual([0, 1, 9].map((n) => nameAt("T1", n)), ["T1", "T2", "T10"])
  assert.equal(nameAt("AZ", 1), "BA")
  assert.equal(nameAt("ZZ", 1), "AAA")
  assert.deepEqual(["B", "AA", "A", "T10", "T2"].sort(byName), ["A", "B", "AA", "T2", "T10"])
})

test("halves round away from zero, as the Ruby layouts round them", () => {
  assert.deepEqual([0.5, 1.5, -0.5, -1.5, 2.4, -2.6].map(round), [1, 2, -1, -2, 2, -3])
})
