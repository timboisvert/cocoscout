# frozen_string_literal: true

# One of an organization's own templates (Newsletters, Templates): a layout
# of blocks (EmailBlocks) and a subject an email is started from. It is made
# from a starter ("Make it yours"), saved from an email ("Save as a
# template"), copied from another, or made empty to be built. The starters
# that come with CocoScout are not rows: they are NewsletterStarters.
#
# What only a template's blocks can hold (a rule in place of fixed shows, a
# marked spot, {{month}}) is described in NewsletterTemplateParts, and
# turned into a real draft by NewsletterTemplateFill.
class NewsletterTemplate < ApplicationRecord
  include NewsletterTemplateParts

  NAME_MAX = 80

  belongs_to :organization
  belongs_to :created_by, class_name: "User", optional: true
  # The email it was saved from, while that email exists.
  belongs_to :saved_from_email, class_name: "FollowerEmail", optional: true
  # The pictures its image blocks show: the same files as the email it was
  # saved from, and handed on to each email started from it.
  has_many_attached :images

  validates :name, presence: true, length: { maximum: NAME_MAX }

  # The ones used most lately first, then the newest.
  scope :listed, -> { order(Arel.sql("newsletter_templates.last_used_at DESC NULLS LAST"), created_at: :desc, id: :desc) }

  def starter? = false

  # Its blocks are cleaned the way an email's are (EmailBlocks.clean), which
  # asks this of an email.
  def scouting_report? = false

  # An email was started from it.
  def used!(at: Time.current)
    self.class.where(id: id).update_all([ "uses_count = uses_count + 1, last_used_at = ?", at ])
    reload
  end

  # "Make a copy": the same blocks, subject, and pictures under a new name.
  def copy!(user: nil)
    copy = organization.newsletter_templates.create!(name: "Copy of #{name}".first(NAME_MAX), subject: subject, preheader: preheader,
                                                     settings: settings, blocks: self.class.fresh_ids(blocks), created_by: user)
    images.blobs.each { |blob| copy.images.attach(blob) }
    copy
  end

  class << self
    # "Make it yours": a starter, copied into the organization's own
    # templates so it can be changed.
    def from_starter!(organization, starter, user: nil)
      organization.newsletter_templates.create!(name: starter.name, subject: starter.subject, settings: starter.settings,
                                                blocks: fresh_ids(starter.blocks), starter_key: starter.key, created_by: user)
    end

    # "Save as a template": an email's layout, with its words and pictures.
    # The dates it named are left behind, since they will have passed by the
    # time it is used again: a show block becomes a date chosen each time,
    # and a lineup becomes shows picked each time, or everything coming up
    # when that is what it was.
    def from_email!(email, name:, user: nil)
      blocks = email.content_blocks.map { |block| without_dates(block.except("legacy")) }
      template = email.organization.newsletter_templates.create!(name: name.to_s.squish.first(NAME_MAX), subject: email.subject, preheader: email.preheader,
                                                                 blocks: fresh_ids(blocks), saved_from_email: email, created_by: user)
      email.images.blobs.each { |blob| template.images.attach(blob) }
      template
    end

    # The templates every organization starts with, made its own the first
    # time it opens Templates. Once only: one it deletes is never made again.
    def made_for!(organization)
      return if organization.newsletter_templates_made_at

      organization.with_lock do
        next if organization.newsletter_templates_made_at

        NewsletterStarters::MADE_FOR_EVERYONE.each do |key|
          next if organization.newsletter_templates.exists?(starter_key: key)

          from_starter!(organization, NewsletterStarters.find(organization, key))
        end
        organization.update_columns(newsletter_templates_made_at: Time.current)
      end
    end

    def fresh_ids(blocks)
      Array(blocks).map { |block| block.deep_dup.merge("id" => EmailBlocks.new_id) }
    end

    def without_dates(block)
      case block["type"]
      when "show" then block.merge("show_id" => nil, "pick" => "upcoming")
      when "discount" then block.merge("show_id" => nil)
      when "shows"
        rule = block["mode"] == "upcoming" ? EmailShowsRule::DEFAULT.merge("days" => block["days"].to_i.presence_in(EmailShowsRule::DAYS) || 30) : EmailShowsRule::DEFAULT.merge("which" => "pick")
        block.merge("mode" => "pick", "show_ids" => [], "rule" => rule, "layout" => EmailShowsRule.layout(block["layout"]))
      else block
      end
    end
  end
end
