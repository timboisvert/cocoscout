import { PITCH, HEAD, GUTTER, round, div } from "seat_designer/geometry/numbers"

// A seat's rank inside its row, for Best available: from the row's middle
// out ("center"), or from its first seat ("front").
export function rowRank(row, index, count, bestOrder) {
  if (bestOrder === "front") return row * 1000 + index
  return row * 1000 + round(Math.abs(index - (count - 1) / 2) * 2)
}

// Straight rows, top to bottom, each centered: `counts` is the seats in
// each row. Places are from the block's top left corner.
// => { width, height, seats: [{ row, index, dx, dy, rank }] }
export function straightRows(counts, { bestOrder = "center", pitch = PITCH } = {}) {
  const widest = counts.length ? Math.max(...counts) : 0
  const inner = Math.max(widest * pitch, 120)
  const center = GUTTER + div(inner, 2)
  const seats = []
  counts.forEach((count, row) => {
    const offset = center - div((count - 1) * pitch, 2)
    for (let index = 0; index < count; index++) {
      seats.push({ row, index, dx: offset + index * pitch, dy: HEAD + row * pitch, rank: rowRank(row, index, count, bestOrder) })
    }
  })
  return { width: GUTTER + inner + 10, height: HEAD + Math.max(counts.length - 1, 0) * pitch + 18, seats }
}
