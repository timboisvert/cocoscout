# frozen_string_literal: true

# A new segment that opens with its rule already written, from a link on
# another page:
#
#   from_email=<id>&did=opened|clicked|bought|not_opened
#       "Make a segment from these people" on a sent email's report
#   show=<id>
#       "Everyone who bought this date" on a date's sales page
#
# Anything that isn't this organization's is ignored, and the builder
# opens with its usual first rule.
class SegmentPrefill
  DID = {
    "opened" => [ "opened", "Opened" ], "clicked" => [ "clicked", "Clicked" ],
    "bought" => [ "bought_from_email", "Bought from" ], "not_opened" => [ "not_opened", "Didn't open" ]
  }.freeze
  USUAL = { "match" => "all", "conditions" => [ { "type" => "bought", "target" => "any", "when" => "ever" } ] }.freeze

  def initialize(organization, params)
    @organization = organization
    @params = params
  end

  # [rule, name]
  def rule_and_name
    from_email || from_show || [ USUAL.deep_dup, nil ]
  end

  private

  def from_email
    type, words = DID[@params[:did].to_s]
    email = type && @organization.follower_emails.newsletters.where.not(sent_at: nil).find_by(id: @params[:from_email])
    return nil unless email

    condition = { "type" => type, "email" => email.id }
    condition["link"] = "any" if type == "clicked"
    [ { "match" => "all", "conditions" => [ condition ] }, "#{words} “#{email.subject.presence || 'an email'}”".truncate(90) ]
  end

  def from_show
    return nil if @params[:show].blank?

    show = Show.joins(:production).includes(:production).where(productions: { organization_id: @organization.id }).find_by(id: @params[:show])
    return nil unless show

    rule = { "match" => "all", "conditions" => [ { "type" => "bought", "target" => "show:#{show.id}", "when" => "ever" } ] }
    [ rule, SegmentSentence.new(@organization, rule).summary.truncate(90) ]
  end
end
