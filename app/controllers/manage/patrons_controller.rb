# frozen_string_literal: true

module Manage
  # Ticketing → Patrons (the 1.7 plan's §3): everyone who purchased or gave,
  # one record per person, matched by email within the organization.
  # Whoever reads Ticketing reads patrons; whoever manages Ticketing writes
  # notes, merges, groups households, and removes a patron's details.
  class PatronsController < Manage::TicketingBaseController
    WHO = %w[members subscribers givers].freeze
    VISITS = { "first_this_month" => "First visit this month", "not_in_a_year" => "Haven't been back in a year" }.freeze

    before_action :ensure_patrons
    before_action :set_patron, only: %i[show note merge household destroy]
    before_action :ensure_can_change, only: %i[note merge household destroy]

    def index
      scope = patrons.includes(:emails)
      @who = params[:who].presence_in(WHO)
      scope = scope.public_send(@who) if @who
      @visit = params[:visit].presence_in(VISITS.keys)
      scope = scope.where(first_seen_at: Time.current.beginning_of_month..) if @visit == "first_this_month"
      scope = scope.where(last_visit_at: ...1.year.ago) if @visit == "not_in_a_year"
      @query = params[:q].to_s.strip
      scope = scope.matching(@query) if @query.present?
      scope = scope.order(Arel.sql("patrons.last_visit_at DESC NULLS LAST"), id: :desc)

      respond_to do |format|
        format.html do
          @total = scope.count
          @pagy, @patrons = pagy(scope, limit: 50)
        end
        format.csv { send_data patrons_csv(scope), filename: "patrons-#{Date.current.iso8601}.csv", type: "text/csv" }
      end
    end

    # The search in the merge and household windows: patrons by name or
    # email, never this one.
    def search
      found = params[:q].to_s.strip.length >= 2 ? patrons.matching(params[:q]).where.not(id: params[:except]).includes(:emails).order(:name).limit(8) : []
      render json: { patrons: found.map { |patron| { id: patron.id, name: patron.display_name, email: patron.primary_email, initials: patron.initials } } }
    end

    def show
      Patrons::Figures.refresh!(@patron)
      @sees_gifts = helpers.module_access?(:donations)
      @history = Patrons::History.new(@patron, donations: @sees_gifts)
      # This patron's payments on a saved card (Plans and renewals, for one person).
      @plans = Ticketing::PlansPage.new(Current.organization, patron: @patron)
      @notes = @patron.notes.includes(user: :default_person).order(created_at: :desc).to_a
      @lists = Follower.where(organization_id: Current.organization.id, email: @patron.email_list).includes(:mailing_lists).flat_map(&:mailing_lists).uniq
      @other = patrons.includes(:emails).find_by(id: params[:merge_with]) if params[:merge_with].present? && params[:merge_with].to_i != @patron.id
      Patrons::Figures.refresh!(@other) if @other
      @window = @other ? "merge" : params[:window].presence_in(%w[merge household remove note])
    end

    def note
      note = @patron.notes.new(body: params[:body].to_s.strip, user: Current.user, written_by: Current.user.person&.name.presence || Current.user.email_address)
      if note.save
        redirect_to manage_patron_path(@patron), notice: "Note added."
      else
        redirect_to manage_patron_path(@patron, window: "note"), alert: "Write the note before you add it."
      end
    end

    # Merge with another patron: the one chosen in the window stays.
    def merge
      other = patrons.find(params.expect(:other_id))
      keep, gone = params[:keep].to_i == other.id ? [ other, @patron ] : [ @patron, other ]
      gone_name = gone.display_name
      Patrons.merge!(keep, gone)
      redirect_to manage_patron_path(keep), notice: "Merged. #{gone_name}'s orders, emails, and notes are on #{keep.display_name} now."
    end

    # The household window: who's in it, and whether it gets one year-end letter.
    def household
      household = @patron.household
      add = patrons.where(id: Array(params[:add_ids])).where.not(id: @patron.id).to_a
      remove = household ? household.patrons.where(id: Array(params[:remove_ids])).where.not(id: @patron.id).to_a : []
      Patron.transaction do
        if add.any?
          household ||= PatronHousehold.create!(organization: Current.organization)
          # Someone already in another household moves to this one.
          olds = add.filter_map(&:household).uniq - [ household ]
          ([ @patron ] + add).each { |patron| patron.update!(household: household) }
          olds.each(&:tidy!)
        end
        remove.each { |patron| patron.update!(household: nil) }
        household&.update!(one_letter: params[:one_letter] == "1")
        household&.tidy!
      end
      redirect_to manage_patron_path(@patron), notice: household_notice
    end

    # Remove this patron's details.
    def destroy
      name = @patron.display_name
      Patrons.remove_details!(@patron)
      redirect_to manage_patrons_path, notice: "#{name}'s patron record, extra emails, and notes are removed. The orders stay as they were."
    end

    private

    def patrons
      Patron.where(organization_id: Current.organization.id)
    end

    def set_patron
      @patron = patrons.includes(:emails).find(params[:id])
    end

    # Patrons are for organizations on Pro that use Ticketing.
    def ensure_patrons
      redirect_to manage_ticketing_path unless Patrons.for?(Current.organization)
    end

    def ensure_can_change
      redirect_to manage_patron_path(@patron), alert: "Your role can read patrons, not change them." unless helpers.module_change?(:ticketing)
    end

    def household_notice
      household = @patron.reload.household
      household ? "Saved. #{household.name} are one household." : "Saved. #{@patron.display_name} isn't in a household."
    end

    # The same people the page lists, with the contact details the Ticket
    # buyers report carries. Money given only for whoever reads donations.
    def patrons_csv(scope)
      gifts = helpers.module_access?(:donations)
      require "csv"
      CSV.generate do |csv|
        csv << [ "Name", "Emails", "Phone", "A patron since", "Last visit", "Tickets purchased", "Dates attended", "Money spent", ("Money given" if gifts),
                 "Member", "Subscriber" ].compact
        scope.find_each do |patron|
          csv << [ patron.name, patron.email_list.join("; "), patron.phone, patron.first_seen_at&.to_date&.iso8601, patron.last_visit_at&.to_date&.iso8601,
                   patron.tickets_count, patron.dates_attended, format("%.2f", patron.spent_cents / 100.0), (format("%.2f", patron.given_cents / 100.0) if gifts),
                   patron.member ? "Yes" : "No", patron.subscriber ? "Yes" : "No" ].compact
        end
      end
    end
  end
end
