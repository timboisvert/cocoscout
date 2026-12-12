# frozen_string_literal: true

# The public marketing pages.
module MarketingHelper
  # Where an audience's page lives: /for/<slug>, or the older address two of
  # them keep (MarketingAudiences::PAGES, :route).
  def audience_link(slug)
    route = MarketingAudiences.page(slug)&.dig(:route)
    route ? send(route) : audience_path(slug)
  end

  # The thing a line of "The patchwork ends here" replaces, by itself:
  # "Instead of a ticketing site" is "A ticketing site" (MarketingAudiences, :instead).
  def replaced_tool(label)
    label.delete_prefix("Instead of ").upcase_first
  end

  # A small rounded label in the drawn pictures on /ticketing ("On sale",
  # "Sold out"). tone: :plain, :green, :amber, :pink, :dark, or :action.
  MARKETING_CHIP_TONES = {
    plain: "bg-slate-100 text-slate-700",
    green: "bg-green-100 text-green-800",
    amber: "bg-amber-100 text-amber-800",
    pink: "bg-pink-50 text-pink-800",
    dark: "bg-slate-900 text-white",
    action: "bg-pink-600 text-white"
  }.freeze

  def marketing_chip(text, tone = :plain)
    tag.span(text, class: "inline-flex items-center rounded-full px-2.5 py-1 text-xs font-semibold whitespace-nowrap #{MARKETING_CHIP_TONES.fetch(tone)}")
  end

  # The check mark the marketing pages draw: pink at the start of a point in
  # a list unless given classes of its own (white on a green notice).
  def marketing_check(css = "w-[18px] h-[18px] shrink-0 mt-1 text-pink-600")
    tag.svg(tag.path("stroke-linecap": "round", "stroke-linejoin": "round", d: "m4.5 12.75 6 6 9-13.5"),
            class: css, fill: "none", stroke: "currentColor", "stroke-width": 3, viewBox: "0 0 24 24", "aria-hidden": true)
  end

  # A drawn ticket code for the pictures on /ticketing: three corner squares
  # and a scatter between them. It is a picture of a code and scans to
  # nothing; the same seed always draws the same one.
  def drawn_ticket_code(seed: 7, **options)
    size = 25
    random = Random.new(seed)
    cells = Array.new(size) { Array.new(size) { random.rand < 0.46 } }
    [ [ 0, 0 ], [ 0, size - 7 ], [ size - 7, 0 ] ].each do |top, left|
      (-1..7).each do |row|
        (-1..7).each do |column|
          y = top + row
          x = left + column
          next unless y.between?(0, size - 1) && x.between?(0, size - 1)

          inside = row.between?(0, 6) && column.between?(0, 6)
          ring = [ 0, 6 ].include?(row) || [ 0, 6 ].include?(column)
          core = row.between?(2, 4) && column.between?(2, 4)
          cells[y][x] = inside && (ring || core)
        end
      end
    end
    squares = cells.each_with_index.flat_map { |line, y| line.each_index.select { |x| line[x] }.map { |x| "M#{x} #{y}h1v1h-1z" } }.join
    tag.svg(safe_join([ tag.rect(x: -1, y: -1, width: size + 2, height: size + 2, fill: "#ffffff"), tag.path(d: squares, fill: "#0f172a") ]),
            viewBox: "-1 -1 #{size + 2} #{size + 2}", "aria-hidden": true, **options)
  end
end
