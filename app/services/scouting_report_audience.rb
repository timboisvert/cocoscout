# frozen_string_literal: true

# Who an issue of The Scouting Report goes to (newsletters plan, step 5):
# the people who run organizations, picked by what their organization is and
# has used. The choices are kept on the issue (`targets`):
#
#   who       "all" (owners and managers) or "owners"
#   plan      "" (any), "producer", or "pro"
#   contract  "" (doesn't matter), "live" (the organization has a live
#             contract, on either side of it), or "contractor" (it is the
#             contractor on one)
#   sold_tickets, sent_newsletter, upcoming_dates
#             "" (doesn't matter), "yes", or "no"
#
# One email per person, however many organizations they run. Their copy is
# written for one of them: the one they own, else the one that added a date
# most recently. Never anyone who stopped the report, whose address bounced
# or complained (EmailSuppression), or who has no working address.
class ScoutingReportAudience
  Reader = Struct.new(:user, :organization, :owner) do
    def name = user.person&.name.presence || user.email_address
    def first_name = user.person&.name.to_s.split.first.to_s
  end

  WHO = { "all" => "Owners and managers", "owners" => "Owners only" }.freeze
  PLANS = { "" => "Any plan", "producer" => "Producer", "pro" => "Pro" }.freeze
  CONTRACTS = { "" => "Doesn't matter", "live" => "Has a live contract", "contractor" => "Is the contractor on a live contract" }.freeze
  USAGE = {
    "sold_tickets" => "Sold tickets on CocoScout",
    "sent_newsletter" => "Sent a newsletter",
    "upcoming_dates" => "Upcoming dates"
  }.freeze
  USAGE_CHOICES = { "" => "Doesn't matter", "yes" => "Has", "no" => "Has not" }.freeze

  # What the composer posted, as the choices an issue keeps. Whatever else
  # is on `targets` (the test that was sent) is the caller's to carry over.
  def self.targets_from(params)
    posted = params.respond_to?(:to_unsafe_h) ? params.to_unsafe_h : params.to_h
    posted = posted.stringify_keys
    chosen = {
      "who" => posted["who"].to_s.presence_in(WHO.keys) || "all",
      "plan" => posted["plan"].to_s.presence_in(PLANS.keys) || "",
      "contract" => posted["contract"].to_s.presence_in(CONTRACTS.keys) || ""
    }
    USAGE.each_key { |key| chosen[key] = posted[key].to_s.presence_in(USAGE_CHOICES.keys) || "" }
    chosen
  end

  def initialize(email)
    @targets = self.class.targets_from(email.targets || {})
  end

  attr_reader :targets

  # The organizations the choices match.
  def organizations
    @organizations ||= begin
      matched = Organization.includes(:owner).to_a
      matched.select! { |organization| ScoutingReport.plan_for(organization) == targets["plan"] } if targets["plan"].present?
      matched.select! { |organization| contract_ids.include?(organization.id) } if targets["contract"].present?
      USAGE.each_key do |key|
        ids = usage_ids(key)
        case targets[key]
        when "yes" then matched.select! { |organization| ids.include?(organization.id) }
        when "no" then matched.reject! { |organization| ids.include?(organization.id) }
        end
      end
      matched
    end
  end

  # One per person, by name.
  def readers
    @readers ||= begin
      build
      @readers
    end
  end

  def count = readers.size

  def count_words
    people = ActiveSupport::NumberHelper.number_to_delimited(count)
    "#{people} #{count == 1 ? 'person' : 'people'}"
  end

  def organization_count = readers.map { |reader| reader.organization.id }.uniq.size

  # Why someone who runs a matching organization isn't getting it:
  # [[words, people], ...], only the ones that happened.
  def left_out
    readers
    [ [ "Stopped The Scouting Report", @stopped ], [ "Address bounced or marked it as spam", @suppressed ], [ "No working email address", @no_address ] ]
      .select { |_, people| people.positive? }
  end

  # The same person, for a preview or a test written as one organization's
  # reader: its owner, on its plan.
  def self.reader_for(organization)
    organization ? Reader.new(organization.owner, organization, true) : nil
  end

  private

  def build
    matched = organizations
    by_id = matched.index_by(&:id)
    candidates = Hash.new { |hash, user_id| hash[user_id] = [] }
    matched.each { |organization| candidates[organization.owner_id] << [ organization, true ] if organization.owner_id }
    unless targets["who"] == "owners"
      OrganizationRole.where(organization_id: by_id.keys, company_role: "manager").pluck(:user_id, :organization_id).each do |user_id, organization_id|
        organization = by_id[organization_id]
        candidates[user_id] << [ organization, false ] unless organization.owner_id == user_id
      end
    end

    users = User.where(id: candidates.keys).includes(:default_person).to_a
    suppressed = EmailSuppression.where(email: users.map { |user| user.email_address.to_s.strip.downcase }).pluck(:email).to_set
    activity = last_activity(by_id.keys)
    @stopped = @suppressed = @no_address = 0
    @readers = users.filter_map do |user|
      address = user.email_address.to_s.strip.downcase
      if user.deletion_requested_at.present? || !address.match?(URI::MailTo::EMAIL_REGEXP)
        @no_address += 1
        next
      elsif user.scouting_report_stopped_at.present?
        @stopped += 1
        next
      elsif suppressed.include?(address)
        @suppressed += 1
        next
      end

      organization, owner = candidates[user.id].max_by { |candidate, owned| [ owned ? 1 : 0, activity[candidate.id] || candidate.created_at ] }
      Reader.new(user, organization, owner)
    end
    @readers.sort_by! { |reader| reader.name.downcase }
  end

  # When each organization last added a date: what "most recently active"
  # means for someone who manages several and owns none.
  def last_activity(organization_ids)
    Show.joins(:production).where(productions: { organization_id: organization_ids }).group("productions.organization_id").maximum("shows.created_at")
  end

  def contract_ids
    @contract_ids ||= begin
      live = Contract.status_active.where("contract_end_date >= ?", Date.current)
      contractor = ContractConnection.connected.where(contract_id: live.select(:id)).distinct.pluck(:linked_organization_id)
      (targets["contract"] == "contractor" ? contractor : contractor + live.distinct.pluck(:organization_id)).to_set
    end
  end

  def usage_ids(key)
    @usage_ids ||= {}
    @usage_ids[key] ||= case key
    when "sold_tickets" then TicketOrder.was_paid.distinct.pluck(:organization_id)
    when "sent_newsletter" then FollowerEmail.newsletters.where(status: %w[sending sent]).distinct.pluck(:organization_id)
    when "upcoming_dates"
      Production.joins(:shows).where(shows: { canceled: false }).where("shows.date_and_time > ?", Time.current).distinct.pluck(:organization_id)
    end.to_set
  end
end
