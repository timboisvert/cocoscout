# frozen_string_literal: true

# Gmail's own link rule beats the email layout's plain "a { color }", so a
# link with no color of its own showed in Gmail's blue (Tim, 2026-11-30:
# "Notice that blue text in the email?"). The layout runs every email's body
# through this: each link that names no color gets the layout's pink written
# on the tag itself, which every email app honors. A link with its own color
# (a button, a muted link) is left alone.
module EmailLinks
  PINK = "#ec4899"
  OWN_COLOR = /(?:\A|[;\s"'])color\s*:/i

  def self.pink(html)
    html.to_s.gsub(/<a\b[^>]*>/i) do |tag|
      style = tag[/\sstyle\s*=\s*(["'])(.*?)\1/im, 2]
      if style.nil?
        tag.sub(/\A<a\b/i, %(<a style="color: #{PINK};"))
      elsif style.match?(OWN_COLOR)
        tag
      else
        tag.sub(/(\sstyle\s*=\s*["'])/i) { "#{Regexp.last_match(1)}color: #{PINK}; " }
      end
    end.html_safe
  end
end
