# frozen_string_literal: true

# Small shared bits for Newsletters, Templates and Your look.
module NewsletterTemplatesHelper
  # The pictures of posters in a template's small picture, in turn.
  SKETCH_POSTERS = [ "from-rose-300 to-pink-500", "from-indigo-300 to-violet-500", "from-emerald-300 to-teal-500", "from-amber-300 to-orange-500" ].freeze
  SKETCH_BLOCKS = 7

  # The line under a template's name: a starter's own line, or for one of
  # the organization's own, "Yours · Used 4 times · Last on November 20" or
  # "Yours · Saved from an email on December 3".
  def newsletter_template_line(template, organization = Current.organization)
    return template.line if template.starter?

    zone = organization&.time_zone.presence || "Central Time (US & Canada)"
    day = ->(time) { time.in_time_zone(zone).strftime("%B %-d") }
    parts = [ "Yours" ]
    if template.uses_count.positive?
      parts << "Used #{pluralize(number_with_delimiter(template.uses_count), 'time')}"
      parts << "Last on #{day.call(template.last_used_at)}" if template.last_used_at
    elsif template.saved_from_email_id
      parts << "Saved from an email on #{day.call(template.created_at)}"
    end
    parts.join(" · ")
  end

  def newsletter_template_use_path(template, **params)
    template.starter? ? manage_use_newsletter_starter_path(template.key, **params) : manage_use_newsletter_template_path(template, **params)
  end

  # A date in a menu of dates: "Boylesque · Saturday, December 12 at 9:00 PM".
  def newsletter_date_words(show)
    "#{show.secondary_name.presence || show.production.name} · #{show.date_and_time.strftime('%A, %B %-d at %-l:%M %p')}"
  end

  # The look in a few words, beside its swatch: "Classic headings · rounded buttons".
  def newsletter_look_words(organization)
    lettering = EmailLook::EMAIL_FONTS[organization.email_heading_font_key || organization.email_font_key].first
    "#{lettering} headings · #{EmailLook::EMAIL_BUTTON_SHAPES[organization.email_button_shape_key].downcase} buttons"
  end

  def newsletter_button_radius(organization)
    EmailButton::SHAPES.fetch(organization.email_button_shape_key, "4px")
  end

  # What a template's page says about each part that fills itself, as full
  # sentences.
  def newsletter_template_fill_lines(template, organization = Current.organization)
    lines = template.rules.map { |rule| "The lineup: #{EmailShowsRule.words(organization, rule).sub(/\A./, &:downcase)}" }
    lines << "The month's name is written into the subject and the heading when an email is started." if template.month?
    if template.wants == "recent"
      lines << "It is about a date that has happened, chosen each time. It goes to the people who bought tickets to that date."
    elsif template.wants
      lines << "It is about one date, chosen each time. The date's title and day are written into the words."
    end
    lines << "It has a marked spot for your own words. An email started from it has the spot empty, and the check before sending names it until you write there." if template.marked_spots?
    lines
  end
end
