// The designer's document as the picture every map draws from
// (controllers/lib/seat_chart_svg's drawChart), with keys for ids.

export function toPayload(doc) {
  return {
    width: 10, height: 10,
    labels: doc.labels.map((label) => ({ id: label.key, kind: label.kind, text: label.text, x: label.x, y: label.y, width: label.width, height: label.height,
      rotation: label.rotation || 0, shape: label.shape || null })),
    sections: doc.sections.map((section) => ({
      id: section.key, name: section.name, kind: section.kind, x: section.x, y: section.y, width: section.width, height: section.height,
      rotation: section.rotation || 0, free: !!section.arrangement?.free, standing_capacity: section.standing_capacity,
      tables: (section.tables || []).map((table) => ({ label: table.label, cx: table.x, cy: table.y, width: table.width, height: table.height, shape: table.shape,
        rotation: table.rotation || 0, sides: table.sides || [] })),
      seats: (section.seats || []).map((seat) => ({ id: seat.key, label: `${seat.row} ${seat.number}`, row: seat.row, x: seat.x, y: seat.y, kind: seat.kind,
        status: seat.killed ? "killed" : "free", note: seat.note }))
    }))
  }
}

export function seatClass(seat) {
  if (seat.status === "killed") return "fill-gray-100 stroke-gray-300 text-gray-400 [stroke-dasharray:3_2]"
  if (seat.kind === "wheelchair" || seat.kind === "companion") return "fill-sky-100 stroke-sky-400 text-sky-800"
  if (seat.kind === "restricted_view") return "fill-white stroke-gray-400 text-gray-500"
  return "fill-white stroke-gray-400 text-gray-700"
}

export function seatTitle(seat, section) {
  const bits = [`${section.name} ${seat.label}`]
  if (seat.kind === "wheelchair") bits.push("wheelchair space")
  if (seat.kind === "companion") bits.push("companion seat")
  if (seat.kind === "restricted_view") bits.push("restricted view")
  if (seat.status === "killed") bits.push("not for sale")
  if (seat.note) bits.push(seat.note)
  return bits.join(" · ")
}
