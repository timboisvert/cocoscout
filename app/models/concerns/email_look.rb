# frozen_string_literal: true

# The look of an organization's emails to its followers (Newsletters,
# Templates, Your look): what is at the top, its colors, its lettering, the
# shape of its buttons, and what is at the foot. One look per organization.
# The layout (layouts/follower_mailer) and the mailer read it from here.
#
# Every choice left empty is the email as it has always been drawn: the logo
# centered, pink buttons and lines, a light gray page behind the email,
# headings in the same lettering as the words, rounded buttons, and the
# website, social, and ticket page links at the foot.
module EmailLook
  extend ActiveSupport::Concern

  # The quick picks under "Buttons and lines". Any color can be chosen; these
  # were the only five before.
  EMAIL_ACCENTS = { "pink" => "#ec4899", "garnet" => "#7f1d1d", "navy" => "#1e3a8a", "black" => "#111827", "green" => "#047857" }.freeze
  EMAIL_HEX = /\A#\h{6}\z/
  # The page behind the email, as the ticket page has a background behind
  # its white boxes (PageColors). The email itself stays white, with dark
  # words, so it reads the same whatever is chosen.
  EMAIL_PAGE_DEFAULT = "#f5f5f5"

  # Lettering every mail app already has, since an email can't bring its own.
  EMAIL_HEADER_STYLES = %w[logo banner name].freeze
  EMAIL_HEADER_ALIGNS = %w[center left].freeze
  EMAIL_FONTS = {
    "clean" => [ "Clean", "-apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, 'Helvetica Neue', Arial, sans-serif" ],
    "classic" => [ "Classic", "Georgia, 'Times New Roman', Times, serif" ],
    "friendly" => [ "Friendly", "'Trebuchet MS', 'Lucida Grande', Verdana, sans-serif" ],
    "typewriter" => [ "Typewriter", "'Courier New', Courier, monospace" ]
  }.freeze
  EMAIL_BUTTON_SHAPES = { "square" => "Square", "rounded" => "Rounded", "pill" => "Pill" }.freeze

  # A color as the look keeps it ("#be123c"), or nil for anything that isn't
  # one. "BE123C" and "#BE123C" are both read.
  def self.hex(value)
    color = value.to_s.strip.downcase
    color = "##{color}" if color.match?(/\A\h{6}\z/)
    color.match?(EMAIL_HEX) ? color : nil
  end

  # Buttons, links, and the line under the top.
  def email_accent
    EmailLook.hex(email_accent_color) || EMAIL_ACCENTS["pink"]
  end

  # The page behind the email.
  def email_page
    EmailLook.hex(email_page_color) || EMAIL_PAGE_DEFAULT
  end

  # What is at the top: a banner only when one is there to show, the
  # organization's name in type, or its logo (its two letters without one).
  def email_header
    return "banner" if email_header_style == "banner" && email_banner.attached? && email_banner.variable?

    email_header_style == "name" ? "name" : "logo"
  end

  # The logo, or the name in type, on the left or centered.
  def email_header_alignment = email_header_align.presence_in(EMAIL_HEADER_ALIGNS) || "center"

  def email_font_key = email_font.presence_in(EMAIL_FONTS.keys) || "clean"
  def email_font_stack = EMAIL_FONTS[email_font_key].last

  # Headings in lettering of their own; nil while they follow the words.
  def email_heading_font_key = email_heading_font.presence_in(EMAIL_FONTS.keys)
  def email_heading_font_stack = email_heading_font_key && EMAIL_FONTS[email_heading_font_key].last

  def email_button_shape_key = email_button_shape.presence_in(EMAIL_BUTTON_SHAPES.keys) || "rounded"

  # The website and Instagram links at the foot, when the switch is on and
  # there is one to show: [[label, url], ...].
  def email_foot_links
    return [] unless email_footer_links

    [ ([ "Website", email_website_url ] if email_website_url.present?),
      ([ "Instagram", "https://instagram.com/#{email_instagram.to_s.delete('@')}" ] if email_instagram.present?) ].compact
  end

  # Where a follower's reply to a newsletter goes: the address set for
  # Newsletters, else the box office's own.
  def newsletter_reply_address
    newsletter_reply_to.presence || TicketingProfile.find_by(organization: self)&.support_email.presence
  end

  # The postal address every marketing email carries (CAN-SPAM): the one
  # set for emails, else the one on invoices.
  def email_postal_address
    email_mailing_address.presence || invoice_details_with_defaults["address"].to_s.split(/\r?\n/).map(&:strip).compact_blank.join(", ").presence
  end
end
