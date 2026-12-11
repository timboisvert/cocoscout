import { Controller } from "@hotwired/stimulus"
import { drawChart } from "controllers/lib/seat_chart_svg"

// A seat chart as a small picture (manage/seat_charts/_picture), drawn the
// way every map draws it and framed by what is on the chart.
export default class extends Controller {
  static values = { payload: Object, box: String }

  connect() {
    drawChart(this.element, this.payloadValue)
    if (this.boxValue) this.element.setAttribute("viewBox", this.boxValue)
  }
}
