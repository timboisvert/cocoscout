# frozen_string_literal: true

# What a template's blocks say about it, for an organization's own template
# (NewsletterTemplate) and a starter (NewsletterStarters::Starter) alike.
# Anything that answers `blocks`, `subject`, and `settings` can include it.
#
# The parts only a template has, each kept in the block's own hash where the
# rest of the code ignores it:
#   a "shows" block's "rule"     a rule in place of fixed shows (EmailShowsRule)
#   a "shows" block's "layout"   a list, two across, or three across
#   a "show" block's "pick"      "upcoming" or "recent": a date chosen each time
#   a "text" block's "spot"      a marked spot for words written each time
#   {{month}}                    in a heading or the subject: the month's name
module NewsletterTemplateParts
  MONTH = /\{\{\s*month\s*\}\}/
  # What an email started from a template may still be about: a date chosen
  # as it is started. {{show_title}}, {{show_date}}, and {{show_time}} are
  # filled from it.
  WANTS = %w[upcoming recent].freeze

  def template_blocks = Array(blocks).select { |block| block.is_a?(Hash) }

  # A lineup that finds its own dates each time.
  def fills_itself?
    template_blocks.any? { |block| block["type"] == "shows" && EmailShowsRule.fills_itself?(block["rule"]) }
  end

  def rules
    template_blocks.select { |block| block["type"] == "shows" && block["rule"].is_a?(Hash) }.map { |block| block["rule"] }
  end

  def marked_spots? = template_blocks.any? { |block| block["type"] == "text" && block["spot"] }

  def month?
    subject.to_s.match?(MONTH) || template_blocks.any? { |block| block["type"] == "heading" && block["text"].to_s.match?(MONTH) }
  end

  # The date an email started from it is about, chosen each time:
  # "upcoming", "recent", or nil when it is about none.
  def wants
    from_settings = (settings || {})["wants"].to_s.presence_in(WANTS)
    from_settings || template_blocks.filter_map { |block| block["pick"].to_s.presence_in(WANTS) if block["type"] == "show" }.first
  end
end
