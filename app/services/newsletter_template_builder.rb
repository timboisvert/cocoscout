# frozen_string_literal: true

# A template opened in the builder (the Newsletters redesign, page 24). The
# builder is the one an email is written in (email_editor_controller.js and
# manage/follower_emails/_design), working on a template's blocks. It is the
# Design step with one difference: the parts only a template has
# (NewsletterTemplateParts).
#
#   a "several shows" block   holds a rule in place of fixed dates
#                             (EmailShowsRule), and a layout
#   a text block              may be a marked spot for words written each time
#   a show block              is about a date chosen each time
#
# The builder ties one input to one field of a block, so a template's block
# goes to it flat and comes back flat:
#
#   shows   "which", "rule_days", "kind", "contractor_id", "skip" (a list of
#           "sold_out" and "not_on_sale"), "limit", "layout"
#   text    "marks" (a list holding "spot" when it is a marked spot)
#   show    "pick" ("upcoming" or "recent")
#
# `blocks` flattens what the template keeps, `clean` turns what the builder
# posts back into what the template keeps, and `canvas_html` draws the
# template the way the builder shows it: with today's dates, and nothing kept.
module NewsletterTemplateBuilder
  SKIPS = { "sold_out" => "skip_sold_out", "not_on_sale" => "skip_not_on_sale" }.freeze
  PICKS = { "upcoming" => "A date coming up", "recent" => "A date that has just happened" }.freeze
  # What the builder's canvas says in place of a block with nothing to draw
  # today, and under a lineup that found its dates.
  SPOT_LABEL = "A marked spot"
  LINEUP_CAPTION = "Shown with today's dates. An email started from this template gets whatever is coming up on that day."
  NO_DATES = "No dates match today. An email started from this template gets whatever is coming up on that day."
  PICKED_EACH_TIME = "The dates are ticked each time an email is started from this template."
  DATE_EACH_TIME = "The date is chosen each time an email is started from this template."

  module_function

  # What a block added in the builder starts with.
  def defaults
    { "show" => { "pick" => "upcoming" },
      "shows" => flat_rule(EmailShowsRule::DEFAULT).merge("layout" => "list"),
      "text" => { "marks" => [] } }
  end

  # The template's blocks as the builder holds them.
  def blocks(template)
    template.template_blocks.map do |source|
      block = source.deep_dup.except("legacy")
      case block["type"]
      when "text" then block.except("spot").merge("marks" => block["spot"] ? [ "spot" ] : [])
      when "show" then block.merge("pick" => pick(block["pick"]))
      when "shows"
        rule = EmailShowsRule.clean(template.organization, block["rule"].is_a?(Hash) ? block["rule"] : EmailShowsRule::DEFAULT)
        block.except("rule").merge(flat_rule(rule)).merge("layout" => EmailShowsRule.layout(block["layout"]))
      else block
      end
    end
  end

  # What the builder posted, as the blocks the template keeps. Each block is
  # cleaned the way an email's is (EmailBlocks.clean), then given back the
  # parts only a template has.
  def clean(template, posted, order)
    posted = posted.respond_to?(:to_unsafe_h) ? posted.to_unsafe_h : posted.to_h
    EmailBlocks.clean(template, posted, order).map do |block|
      fields = posted[block["id"]].to_h
      case block["type"]
      when "text"
        Array(fields["marks"]).map(&:to_s).include?("spot") ? block.merge("html" => "", "spot" => true) : block.except("spot")
      when "show" then block.merge("show_id" => nil, "pick" => pick(fields["pick"]))
      when "discount" then block.merge("show_id" => nil)
      when "shows"
        skip = Array(fields["skip"]).map(&:to_s)
        rule = EmailShowsRule.clean(template.organization,
                                    "which" => fields["which"], "days" => fields["rule_days"], "kind" => fields["kind"], "contractor_id" => fields["contractor_id"],
                                    "skip_sold_out" => skip.include?("sold_out"), "skip_not_on_sale" => skip.include?("not_on_sale"), "limit" => fields["limit"])
        block.merge("mode" => "pick", "show_ids" => [], "days" => 30, "rule" => rule, "layout" => EmailShowsRule.layout(fields["layout"]))
      else block
      end
    end
  end

  # The template as the builder draws it: through the mailer, like an email
  # being written, with each block under its own id. A lineup shows the
  # dates its rule finds today, a show block the next date (or the last one
  # for a date that has happened), and a marked spot its dashed box. The
  # email it is drawn from is never kept.
  def canvas_html(template, at: Time.current)
    html = nil
    ActiveRecord::Base.transaction do
      email = template.organization.follower_emails.create!(status: "draft", subject: template.subject, preheader: template.preheader,
                                                             blocks: canvas_blocks(template, at: at))
      template.images.blobs.each { |blob| email.images.attach(blob) }
      message = FollowerMailer.canvas(email).message
      html = message.html_part ? message.html_part.body.decoded : message.body.decoded
      raise ActiveRecord::Rollback
    end
    html
  end

  # The blocks that email is drawn from. The "canvas_" parts are read by
  # EmailBlockViews on the builder's canvas only.
  def canvas_blocks(template, at: Time.current)
    organization = template.organization
    dates = {}
    template.template_blocks.map do |source|
      block = source.deep_dup.except("legacy")
      case block["type"]
      when "text"
        block["spot"] ? block.merge("canvas_box" => true, "canvas_label" => SPOT_LABEL, "canvas_note" => NewsletterTemplateFill::SPOT_WORDS) : block
      when "show"
        wants = pick(block["pick"])
        dates[wants] = NewsletterTemplateFill.default_show(organization, wants, at: at) unless dates.key?(wants)
        block.merge("show_id" => dates[wants]&.id, "canvas_note" => DATE_EACH_TIME, "canvas_caption" => DATE_EACH_TIME)
      when "shows"
        rule = block["rule"]
        if EmailShowsRule.fills_itself?(rule)
          block.merge("mode" => "pick", "show_ids" => EmailShowsRule.show_ids(organization, rule, at: at), "canvas_note" => NO_DATES, "canvas_caption" => LINEUP_CAPTION)
        else
          block.merge("mode" => "pick", "show_ids" => [], "canvas_note" => PICKED_EACH_TIME)
        end
      else block
      end
    end
  end

  def pick(value) = value.to_s.presence_in(NewsletterTemplateParts::WANTS) || "upcoming"

  def flat_rule(rule)
    { "which" => rule["which"].to_s, "rule_days" => rule["days"], "kind" => rule["kind"].to_s, "contractor_id" => rule["contractor_id"].to_s,
      "skip" => SKIPS.filter_map { |name, key| name if rule[key] }, "limit" => rule["limit"] }
  end
end
