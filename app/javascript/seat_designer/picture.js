// The chart as a picture and nothing more, where there is no room for the
// designer (a phone): everything on it, framed by what is drawn.

import { drawChart } from "controllers/lib/seat_chart_svg"
import { toPayload } from "seat_designer/payload"
import { box } from "seat_designer/build"
import { union } from "seat_designer/geometry/transform"

const EDGE = 16

// Draws `doc` into `svg`. False when there is nothing on the chart to draw.
export function picture(svg, doc) {
  const boxes = [...doc.sections.map((thing) => box("section", thing)), ...doc.labels.map((thing) => box("label", thing))]
  if (!boxes.length) return false
  drawChart(svg, toPayload(doc))
  const all = union(boxes)
  svg.setAttribute("viewBox", `${all.x - EDGE} ${all.y - EDGE} ${all.width + 2 * EDGE} ${all.height + 2 * EDGE}`)
  return true
}
