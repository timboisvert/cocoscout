# frozen_string_literal: true

# Turns a template into an email on the day it is used (the Newsletters
# redesign, pages 22 and 24). It takes a template's blocks and returns
# blocks with every part that fills itself filled in at that moment:
#
#   a rule in place of fixed shows   becomes the real dates on that day
#                                    (EmailShowsRule)
#   {{month}}                        becomes the name of the month the email
#                                    is started in, in the subject and headings
#   a date chosen each time          a show block's "pick" takes the date
#                                    chosen, and {{show_title}},
#                                    {{show_date}}, and {{show_time}} are
#                                    written from it
#   a marked spot                    is left empty, and stays marked, so the
#                                    check before sending can find it
#
# `template` is an organization's own (NewsletterTemplate) or a starter
# (NewsletterStarters::Starter). `draft!` makes the email; `preview_html`
# draws the same email without keeping it.
class NewsletterTemplateFill
  # A template about one date was used with no date to be about.
  class NeedsShow < StandardError; end

  # What a marked spot reads in the template. In an email started from it,
  # the spot is empty.
  SPOT_WORDS = "Your words go here each time."
  SPOT_PREVIEW = %(<div style="border:1px dashed #9ca3af;border-radius:6px;padding:10px 12px;color:#6b7280;background-color:#f9fafb">#{SPOT_WORDS}</div>).freeze
  FILL_IN = /\{\{\s*(month|show_title|show_date|show_time)\s*\}\}/
  # How far back "a date that has happened" reaches.
  RECENT = 45.days
  CHOICES = 60

  attr_reader :organization, :template, :show, :at

  def initialize(organization, template, show: nil, at: Time.current, preview: false)
    @organization = organization
    @template = template
    @at = at
    @preview = preview
    @show = show || (template.wants && self.class.default_show(organization, template.wants, at: at))
  end

  def subject = fill(template.subject).strip.presence
  def preheader = fill(template.preheader).strip.presence

  # The template's blocks as an email keeps them, each with an id of its own.
  def blocks
    slot_taken = false
    template.template_blocks.map do |source|
      block = source.deep_dup.except("legacy").merge("id" => EmailBlocks.new_id)
      case block["type"]
      when "heading" then block["text"] = fill(block["text"])
      when "text"
        block["html"] = block["spot"] ? (@preview ? SPOT_PREVIEW : "") : fill_html(block["html"])
      when "button" then block["label"] = fill(block["label"])
      when "quote" then block["text"] = fill(block["text"])
      when "discount" then block["words"] = fill(block["words"])
      when "show"
        if block.delete("pick").present? && !slot_taken
          block["show_id"] = show&.id
          slot_taken = true
        end
        block["words"] = fill(block["words"])
      when "shows"
        rule = block.delete("rule")
        block["heading"] = fill(block["heading"])
        if rule.is_a?(Hash)
          block["mode"] = "pick"
          block["show_ids"] = EmailShowsRule.show_ids(organization, rule, at: at)
        end
        block["layout"] = EmailShowsRule.layout(block["layout"]) if block.key?("layout")
      end
      block
    end
  end

  # The draft an email is started as: the template's subject and blocks
  # filled in, its pictures, and the organization's main list (or the list
  # or segment named) to go to. Counts the use of an organization's own
  # template.
  def draft!(user:, list: nil, segment: nil)
    raise NeedsShow if template.wants && show.nil? && !@preview

    email = organization.follower_emails.new(created_by: user, status: "draft")
    main = MailingList.main_for!(organization)
    email.targets = { "list_ids" => [ (list || (segment ? nil : main))&.id ].compact, "segment_ids" => [ segment&.id ].compact }
    # To the people who came (FollowerAudience reads it).
    if template.settings.to_h["audience"] == "bought" && show
      email.targets = email.targets.merge("list_ids" => [], "segment_ids" => [], "bought_production_ids" => [ show.production_id ])
    end
    email.subject = subject
    email.preheader = preheader
    email.blocks = blocks
    email.save!
    template.images.blobs.each { |blob| email.images.attach(blob) } if template.respond_to?(:images)
    template.used!(at: at) if template.respond_to?(:used!) && !@preview
    email
  end

  class << self
    # The template as the email it would start today, exactly as the mailer
    # draws it, with a marked spot shown as its dashed box. Nothing is kept.
    def preview_html(organization, template, first_name: nil, dark: false)
      html = nil
      ActiveRecord::Base.transaction do
        email = new(organization, template, preview: true).draft!(user: nil)
        message = FollowerMailer.preview(email, first_name, dark: dark).message
        html = message.html_part ? message.html_part.body.decoded : message.body.decoded
        raise ActiveRecord::Rollback
      end
      html
    end

    # The dates an email started from a template can be about: the ones
    # coming up, soonest first, or the ones just past, latest first.
    def show_choices(organization, wants, at: Time.current)
      shows = Show.joins(:production).includes(:production).where(productions: { organization_id: organization.id }, canceled: false)
      if wants.to_s == "recent"
        shows.where(date_and_time: (at - RECENT)..at).order(date_and_time: :desc).limit(CHOICES).to_a
      else
        shows.where(date_and_time: at..).order(:date_and_time).limit(CHOICES).to_a
      end
    end

    def default_show(organization, wants, at: Time.current)
      show_choices(organization, wants, at: at).first
    end

    # Only this organization's own date.
    def find_show(organization, id)
      return nil if id.blank?

      Show.joins(:production).includes(:production).find_by(productions: { organization_id: organization.id }, id: id)
    end

    # Whether an email still has a marked spot nobody has written in. The
    # check before sending asks this (FollowerEmailCheck).
    def empty_spot?(email) = empty_spots(email).any?

    def empty_spots(email)
      email.content_blocks.select do |block|
        block["type"] == "text" && block["spot"] && ActionController::Base.helpers.strip_tags(block["html"].to_s).squish.blank?
      end
    end

    # What a block made from a template carries that the composer doesn't
    # post: its marked spot, and a lineup's layout. EmailBlocks.clean merges
    # it in, so saving in the composer never loses either. `previous` is the
    # block as the email holds it now, `fields` what was posted for it.
    def carried(previous, type, fields)
      case type.to_s
      when "text" then previous.is_a?(Hash) && previous["spot"] ? { "spot" => true } : {}
      when "shows"
        layout = fields.to_h["layout"].to_s.presence_in(EmailShowsRule::LAYOUTS.keys) ||
                 (previous.is_a?(Hash) ? previous["layout"].to_s.presence_in(EmailShowsRule::LAYOUTS.keys) : nil)
        layout ? { "layout" => layout } : {}
      else {}
      end
    end
  end

  private

  def values
    @values ||= begin
      zone = organization.time_zone.presence || "Central Time (US & Canada)"
      {
        "month" => at.in_time_zone(zone).strftime("%B"),
        "show_title" => show ? (show.secondary_name.presence || show.production.name) : (@preview ? "your show" : ""),
        "show_date" => show ? show.date_and_time.strftime("%A, %B %-d") : (@preview ? "its date" : ""),
        "show_time" => show ? show.date_and_time.strftime("%-l:%M %p") : (@preview ? "its time" : "")
      }
    end
  end

  def fill(text)
    text.to_s.gsub(FILL_IN) { values[Regexp.last_match(1)] }
  end

  def fill_html(html)
    html.to_s.gsub(FILL_IN) { ERB::Util.html_escape(values[Regexp.last_match(1)]) }
  end
end
