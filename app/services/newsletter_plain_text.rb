# frozen_string_literal: true

# The plain-text version every newsletter carries beside its HTML, made by
# itself from the same blocks (EmailBlockViews): spam filters mark an
# HTML-only email down, and some readers ask for text.
module NewsletterPlainText
  RULE = "-" * 40

  module_function

  def from(views, footer: [])
    parts = views.filter_map { |view| send(:"#{view[:type]}_text", view).presence }
    (parts + [ RULE, footer.join("\n") ]).join("\n\n").gsub(/\n{3,}/, "\n\n").strip + "\n"
  end

  def heading_text(view) = view[:text].to_s.upcase
  def text_text(view) = html_to_text(view[:html])
  def image_text(view) = [ view[:alt].presence && "[#{view[:alt]}]", view[:link] ].compact.join(" ")
  def button_text(view) = "#{view[:label]}: #{view[:url]}"
  def divider_text(_view) = RULE
  def quote_text(view) = [ %("#{view[:text]}"), view[:by].presence && "  #{view[:by]}" ].compact.join("\n")
  def social_text(view) = view[:links].map { |label, url| "#{label}: #{url}" }.join("\n")
  def follow_text(view) = "#{view[:label]}: #{view[:url]}"
  def masthead_text(view) = [ "THE SCOUTING REPORT", "News for CocoScout Producers", view[:issue].presence ].compact.join("\n")

  def show_text(view)
    [ view[:words].presence, view[:title].to_s.upcase, view[:tagline].presence, [ view[:when], view[:place] ].compact_blank.join(" · "),
      view[:also], view[:description].presence, view[:seller_line], view[:facts_line], (view[:url] && "#{view[:button]}: #{view[:url]}") ].compact.join("\n")
  end

  def shows_text(view)
    rows = view[:rows].map do |row|
      [ "#{row[:title]}, #{[ row[:when], row[:place] ].compact_blank.join(' · ')}", (row[:url] && "  #{row[:button]}: #{row[:url]}") ].compact.join("\n")
    end
    [ view[:heading].presence&.upcase, *rows ].compact.join("\n")
  end

  def course_text(view)
    [ view[:title].to_s.upcase, view[:subtitle].presence, [ view[:dates], view[:price] ].compact_blank.join(" · "),
      (view[:url] && "Sign up: #{view[:url]}") ].compact.join("\n")
  end

  def discount_text(view)
    [ view[:words].presence, "Code: #{view[:code]}", (view[:url] && "Use it: #{view[:url]}") ].compact.join("\n")
  end

  def feature_text(view)
    [ view[:heading].to_s.upcase, html_to_text(view[:html]), (view[:url].present? && view[:label].present? ? "#{view[:label]}: #{view[:url]}" : nil) ].compact_blank.join("\n")
  end

  def also_new_text(view)
    [ view[:heading].presence&.upcase, *view[:items].map { |item| "- #{item}" } ].compact.join("\n")
  end

  # A text block's HTML as words (EmailPlainText): links keep their address,
  # lists their dashes, paragraphs their blank line.
  def html_to_text(html) = EmailPlainText.from_html(html.to_s)
end
