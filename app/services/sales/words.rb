# frozen_string_literal: true

module Sales
  # A sales text's or email's body, which is rich text (Tim, 2026-12-29:
  # "rich text, not plain text") or the plain words every body was before
  # then. Rich text is the editor's HTML, kept to a short list of tags:
  # bold, italic, links, lists, a heading, and a quote. Plain words still
  # read as they always did, so nothing already written changes.
  #
  #   html(body)        the email's HTML part, and what a page shows
  #   text(body)        the email's plain part
  #   for_editor(body)  what the editor opens with
  #   join(body, more)  the body with a signature after it
  module Words
    TAGS = %w[div p br strong b em i del a ul ol li blockquote h1].freeze
    ATTRIBUTES = %w[href].freeze
    URL = %r{\bhttps?://[^\s<"]+[^\s<".,;:!?)]}

    module_function

    def rich?(body) = body.to_s.match?(/\A\s*<(?:#{TAGS.join('|')})\b/i)
    def blank?(body) = text(body).blank?

    # Only the tags above, and only web and mail links.
    def clean(body)
      raw = Nokogiri::HTML5.fragment(body.to_s)
      raw.css("script, style").each(&:remove)
      html = Rails::HTML5::SafeListSanitizer.new.sanitize(raw.to_html, tags: TAGS, attributes: ATTRIBUTES)
      fragment = Nokogiri::HTML5.fragment(html)
      fragment.css("a").each { |link| link.replace(link.children) unless link["href"].to_s.match?(/\A(?:https?:|mailto:)/i) }
      fragment.to_html.strip
    end

    def html(body)
      return plain_html(body) unless rich?(body)

      fragment = Nokogiri::HTML5.fragment(clean(body))
      # An address typed out, or filled in for the lead, presses too.
      fragment.xpath(".//text()[not(ancestor::a)]").each do |node|
        next unless node.text.match?(URL)

        linked = ERB::Util.html_escape(node.text).to_str.gsub(URL) { |url| %(<a href="#{url}">#{url.sub(%r{\Ahttps?://}, '')}</a>) }
        node.replace(Nokogiri::HTML5.fragment(linked))
      end
      fragment.css("div, p, h1, blockquote, ul, ol").each { |block| block["style"] = "margin:0 0 14px" if block.parent == fragment }
      fragment.css("h1").each { |heading| heading["style"] = "margin:0 0 14px;font-size:18px;font-weight:bold" }
      fragment.css("blockquote").each { |quote| quote["style"] = "margin:0 0 14px;padding-left:12px;border-left:3px solid #d1d5db;color:#4b5563" }
      fragment.to_html
    end

    def plain_html(body)
      body.to_s.split(/\n{2,}/).map do |paragraph|
        safe = ERB::Util.html_escape(paragraph).to_str
        safe = safe.gsub(/(?<!")#{URL}/) { |url| %(<a href="#{url}">#{url.sub(%r{\Ahttps?://}, '')}</a>) }
        %(<p style="margin:0 0 14px">#{safe.gsub("\n", '<br>')}</p>)
      end.join
    end

    # The plain part: paragraphs with an empty line between them, a list as
    # lines that start with a dash, and a link as its words and its address.
    def text(body)
      return body.to_s unless rich?(body)

      fragment = Nokogiri::HTML5.fragment(clean(body))
      fragment.css("a").each do |link|
        href = link["href"].to_s.sub(/\Amailto:/i, "")
        words = link.text.strip
        link.replace(Nokogiri::XML::Text.new(words.blank? || href.include?(words) ? href : "#{words} (#{href})", fragment.document))
      end
      fragment.css("br").each { |br| br.replace(Nokogiri::XML::Text.new("\n", fragment.document)) }
      fragment.css("ol").each { |list| list.css("> li").each_with_index { |item, i| item.prepend_child(Nokogiri::XML::Text.new("#{i + 1}. ", fragment.document)) } }
      fragment.css("ul > li").each { |item| item.prepend_child(Nokogiri::XML::Text.new("- ", fragment.document)) }
      fragment.css("li").each { |item| item.add_child(Nokogiri::XML::Text.new("\n", fragment.document)) }
      fragment.css("div, p, h1, blockquote, ul, ol").each { |block| block.add_child(Nokogiri::XML::Text.new("\n\n", fragment.document)) }
      fragment.text.gsub(/[ \t]+\n/, "\n").gsub(/\n{3,}/, "\n\n").strip
    end

    # Plain words open in the editor as the paragraphs they are.
    def for_editor(body)
      return body.to_s if rich?(body)

      body.to_s.split(/\n{2,}/).map { |paragraph| "<div>#{ERB::Util.html_escape(paragraph).to_str.gsub("\n", '<br>')}</div>" }.join("<div><br></div>")
    end

    # more is plain words: a name, or a name and "CocoScout" under it.
    def join(body, more)
      return "#{body}\n\n#{more}" unless rich?(body)

      "#{body}<div>#{ERB::Util.html_escape(more).to_str.gsub("\n", '<br>')}</div>"
    end

    # What someone typed, ready to keep: rich text cleaned, plain words trimmed.
    def keep(body)
      body = body.to_s.gsub(/\r\n?/, "\n").strip
      rich?(body) ? clean(body) : body
    end
  end
end
