# frozen_string_literal: true

module Manage
  class ContractsController < ManageController
    include CrossOrgPersonLookup

    before_action :set_contract, except: %i[ index all create completed ]

    # How long a freshly signed (or activated) contract stays in the hub's
    # "in motion" list before it's just another active contract.
    RECENTLY_SIGNED_WINDOW = 30.days

    # How the hub words a past-due payment, most urgent first: nobody has done
    # anything about it, it's staged in a payout run that hasn't gone out, or
    # it's in a run that has. Colors match the money pages' in-draft/in-flight.
    PAYMENT_STAGE_LABELS = {
      overdue: [ "overdue", "red" ],
      in_draft: [ "staged in a draft run", "amber" ],
      in_flight: [ "in flight", "blue" ]
    }.freeze

    # Money we owe them is a payout; money they owe us is an incoming payment.
    # The badge says which, so "overdue" never leaves you guessing which way the
    # money was going. A group with both falls back to the neutral word.
    def self.payment_stage_noun(payments)
      plural = payments.size > 1
      if payments.all?(&:direction_outgoing?)
        plural ? "payouts" : "Payout"
      elsif payments.all?(&:direction_incoming?)
        plural ? "incoming payments" : "Incoming payment"
      else
        plural ? "payments" : "Payment"
      end
    end

    def index
      @contracts = Current.organization.contracts.includes(:contract_payments, :space_rentals)

      # Active and completed contracts ordered by start date
      @active_contracts = @contracts.status_active.order(:contract_start_date)
      @draft_contracts = @contracts.status_draft
      @completed_contracts = @contracts.status_completed.or(@contracts.status_cancelled).order(contract_end_date: :desc)

      # The hub shows what's in motion — out for signature, ready to send, an
      # amendment waiting on a signature, drafts, and anything signed lately —
      # not the whole book. The rest lives on All Contracts.
      load_in_motion_contracts

      active_contract_ids = @active_contracts.map(&:id)

      # Month navigation for the unified calendar. Past months stay reachable so
      # overdue payments and earlier events are never hidden.
      @current_month = if params[:month].present?
        Date.parse(params[:month]).in_time_zone.beginning_of_month
      else
        Time.current.beginning_of_month
      end
      @prev_month = @current_month - 1.month
      @next_month = @current_month + 1.month
      @can_go_prev = true
      @can_go_next = true

      month_start = @current_month.to_date
      month_end = @current_month.end_of_month.to_date
      window_start = month_start.beginning_of_day
      window_end = month_end.end_of_day

      # Unified calendar items: space rentals (when the space is booked) + payments
      # (when money is due) + a "what the night made" bar for each show that has
      # happened, bucketed by date. Upcoming shows aren't plotted on their own —
      # each contract booking is a SpaceRental with a linked Show, so plotting
      # both double-listed every booking.
      #
      # When a payment is due on the same day as a rental for the same contract, we
      # fold it onto the rental card instead of adding a separate payment pill.
      @calendar_items_by_date = Hash.new { |h, k| h[k] = [] }

      # Nights that have happened: one bar per contract show saying what the
      # night made us, all in (tickets we sold, less what we handed them, plus
      # what they paid us). The payments that settle a night fold into its bar
      # rather than showing as their own pills. Money data was preloaded for
      # every active contract in load_in_motion_contracts.
      # A night whose booking is on the calendar as a rental folds onto that
      # rental's card (see below); one with no rental gets a bar of its own.
      absorbed_payment_ids = Set.new
      nights_by_contract_date = Hash.new { |h, k| h[k] = [] }
      @active_contracts.each do |contract|
        contract.money_shows.each do |show|
          date = show.date_and_time&.to_date
          next unless date && date >= month_start && date <= month_end && date < Date.current

          result = contract.night_result(show)
          next unless result

          result[:payments].each { |p| absorbed_payment_ids << p.id }
          nights_by_contract_date[[ contract.id, date ]] << result
        end
      end

      # Money only appears on days that have arrived: what a past night made,
      # what fell due and whether it's late. Days still ahead carry the booking
      # alone — no "+$60" or "−TBD" on a show that hasn't happened.
      payments = ContractPayment
        .joins(:contract)
        .includes(:contract, payout_contribution: :payout_batch)
        .where(contracts: { organization_id: Current.organization.id, status: "active" })
        .where(due_date: month_start..[ month_end, Date.current ].min)
        .to_a
        .reject { |p| absorbed_payment_ids.include?(p.id) }

      # Group payments by [contract_id, date] so rentals can claim same-day payments.
      payments_by_contract_date = payments.group_by { |p| [ p.contract_id, p.due_date ] }
      claimed_keys = Set.new

      SpaceRental
        .where(contract_id: active_contract_ids)
        .where(starts_at: window_start..window_end)
        .includes(:contract, :location, :location_space)
        .find_each do |rental|
          key = [ rental.contract_id, rental.starts_at.to_date ]
          # Only the first rental for a contract+date claims that day's payments,
          # so an amount is never shown twice.
          first_for_day = claimed_keys.add?(key)
          rental_payments = first_for_day ? (payments_by_contract_date[key] || []) : []
          # The night's number rides on the same card as its booking.
          rental_nights = first_for_day ? (nights_by_contract_date.delete(key) || []) : []
          @calendar_items_by_date[rental.starts_at.to_date] << {
            type: :rental,
            sort_key: [ 1, rental.starts_at ],
            at: rental.starts_at,
            record: rental,
            contract: rental.contract,
            payments: rental_payments,
            nights: rental_nights
          }
        end

      # Nights with no rental card to ride on stand on their own.
      nights_by_contract_date.each do |(contract_id, date), results|
        contract = @active_contracts.find { |c| c.id == contract_id }
        results.each do |result|
          @calendar_items_by_date[date] << {
            type: :night,
            sort_key: [ 1, result[:show].date_and_time ],
            record: result[:show],
            contract: contract,
            result: result
          }
        end
      end

      # Remaining payments (no rental on the same contract+day) render on their own.
      payments_by_contract_date.each do |key, pmts|
        next if claimed_keys.include?(key)
        pmts.each do |payment|
          @calendar_items_by_date[payment.due_date] << {
            type: :payment,
            sort_key: [ 0, payment.due_date.to_time ],
            record: payment,
            contract: payment.contract,
            late: payment.late?,
            incoming: payment.direction_incoming?
          }
        end
      end

      @calendar_items_by_date.each_value { |items| items.sort_by! { |i| i[:sort_key] } }

      # Contract stats for this year
      year_start = Date.current.beginning_of_year
      year_end = Date.current.end_of_year

      # All payments for active/completed contracts this year (incoming only)
      year_payments = ContractPayment
        .joins(:contract)
        .where(contracts: { organization_id: Current.organization.id })
        .where.not(contracts: { status: %w[draft cancelled] })
        .where(direction: "incoming")

      # Money received (paid incoming payments this year)
      @money_received = year_payments
        .where(status: "paid")
        .where("contract_payments.updated_at >= ? AND contract_payments.updated_at <= ?", year_start, year_end)
        .where.not(amount: nil)
        .sum(:amount)

      # Money remaining (pending incoming payments)
      @money_remaining = year_payments
        .where(status: "pending")
        .where.not(amount: nil)
        .sum(:amount)

      # Overdue: pending payments past their due date on active contracts,
      # whatever month they fell in — what's owed to us, and what we owe them.
      # Filtered in Ruby through ContractPayment#late?, so money already riding a
      # submitted payout run isn't counted as past due (it's on its way).
      overdue_payments = ContractPayment
        .joins(:contract)
        .includes(:contract, payout_contribution: :payout_batch)
        .where(contracts: { organization_id: Current.organization.id, status: "active" })
        .where(status: "pending")
        .where("due_date < ?", Date.current)
        .to_a
        .select(&:late?)
      @overdue_incoming = overdue_payments.select { |p| p.direction_incoming? && p.amount }.sum { |p| p.amount.to_d }
      @overdue_outgoing = overdue_payments.select { |p| p.direction_outgoing? && p.amount }.sum { |p| p.amount.to_d }
      @overdue_count = overdue_payments.size

      # What this year's contracts made vs cost us (gross model — ticket revenue
      # counts as made for our-sale deals, contractor shares as cost; flat deals
      # use their payments by direction). Both sides shown, not one net number.
      year_contract_money = Contract.preload_money_data(
        Current.organization.contracts
          .where.not(status: %w[draft cancelled])
          .where("contracts.contract_start_date >= ? AND contracts.contract_start_date <= ?", year_start, year_end)
      ).map(&:money_display)
      @contracts_made = year_contract_money.sum { |d| d[:made] }
      @contracts_cost = year_contract_money.sum { |d| d[:cost] }
    end

    # Every current contract (active + drafts), sortable by upcoming start or by
    # name. Past ones have their own page.
    def all
      @sort = params[:sort] == "name" ? "name" : "upcoming"
      contracts = Current.organization.contracts.includes(:contract_payments, :space_rentals, :production)
      active = contracts.status_active.to_a
      drafts = contracts.status_draft.to_a
      @contracts = if @sort == "name"
        (active + drafts).sort_by { |c| [ c.contractor_name.to_s.downcase, c.created_at ] }
      else
        # By start date; drafts without a date bring up the rear, newest first.
        dated, undated = (active + drafts).partition(&:contract_start_date)
        dated.sort_by { |c| [ c.contract_start_date, c.status_draft? ? 1 : 0, c.contractor_name.to_s.downcase ] } +
          undated.sort_by { |c| -c.created_at.to_i }
      end
      Contract.preload_money_data(@contracts)
    end

    def completed
      @completed_contracts = Current.organization.contracts
        .includes(:contract_payments, :space_rentals)
        .status_completed
        .or(Current.organization.contracts.status_cancelled)
        .order(contract_end_date: :desc)
    end

    def show
      # In-progress drafts are edited in the wizard. But an e-sign contract that's
      # been signed/sent (awaiting_send / out_for_signature) is viewable here —
      # read-only, so you can see its status and revoke — even though it's still
      # technically a draft until the counterparty signs.
      if @contract.status_draft? && (!@contract.signing_mode_esign? || @contract.signing_unsent?)
        redirect_to manage_resume_contract_wizard_path(@contract) and return
      end

      # Generate the signed PDF if it's executed but doesn't have one yet
      # (covers contracts signed before PDF generation existed).
      @contract.ensure_signed_pdf!

      # Sync any paid course offering payouts to contract payments
      @contract.sync_course_payouts_to_payments

      @payments = @contract.contract_payments.by_due_date
      @documents = @contract.contract_documents.recent
      @rentals = @contract.space_rentals.includes(:location, :location_space).order(:starts_at)
      @productions = [ @contract.production ].compact
      # What removed dates left to do (tickets, staff), until it's done.
      @date_removal_follow_up = ContractDateRemovalImpact.follow_up(@contract)
      # Dates changed on this contract whose cast or staff haven't been told.
      scope = ShowChange.open.where(contract_id: @contract.id)
      scope = scope.or(ShowChange.open.where(production_id: @contract.production_id)) if @contract.production_id
      @untold_changes = scope.includes(:notices).order(:was_starts_at).select(&:waiting?)
      # What the contractor has asked about its dates and nobody has answered
      # (ContractDateRequests). One the calendar has passed by is left out; the
      # daily pass closes it.
      @date_requests = @contract.date_requests.where(status: "open").includes(:show, :organization, :requested_by)
                                .order(:created_at).reject(&:lapsed?)
      # The contractor's own organization on CocoScout, requested or connected
      # (ContractConnections).
      @connection = @contract.connections.live.includes(:linked_organization, :linked_production, :requested_by).first
    end

    # The contractor requested to connect the contract to their own
    # organization: yes (with how far it goes for later contracts), no (with
    # a note), and ending it later. Their dates and numbers are LinkedDates'.
    # Nothing connects it yet: the organization lets the contractor know it
    # can be, once (ContractConnections.tell!).
    def tell_connection
      if ContractConnections.tell!(@contract, user: Current.user)
        redirect_to manage_contract_path(@contract), notice: "#{@contract.contractor_name} has been notified."
      else
        redirect_to manage_contract_path(@contract)
      end
    end

    def accept_connection
      connection = @contract.connections.requested.first
      if connection
        ContractConnections.accept!(connection, user: Current.user, later_contracts: params[:later_contracts])
        redirect_to manage_contract_path(@contract),
                    notice: "Connected to #{connection.linked_organization.name}. #{@contract.contractor_name} has been notified."
      else
        redirect_to manage_contract_path(@contract), notice: "That request was already answered."
      end
    end

    def decline_connection
      connection = @contract.connections.requested.first
      if connection
        ContractConnections.decline!(connection, user: Current.user, note: params[:answer_note])
        redirect_to manage_contract_path(@contract), notice: "#{@contract.contractor_name} has been notified."
      else
        redirect_to manage_contract_path(@contract), notice: "That request was already answered."
      end
    end

    def unlink_connection
      connection = @contract.connections.connected.first
      if connection
        ContractConnections.unlink!(connection, user: Current.user)
        redirect_to manage_contract_path(@contract),
                    notice: "Unlinked from #{connection.linked_organization.name}. #{@contract.contractor_name} has been notified."
      else
        redirect_to manage_contract_path(@contract), notice: "This contract isn't connected."
      end
    end

    # Whose poster, wide image and description the ticket page for this show
    # uses while connected: the contractor's, or this organization's own (LinkedArt).
    def update_connection_images
      connection = @contract.connections.connected.first
      connection&.update!(use_own_images: params[:use_own_images] == "1")
      redirect_to manage_contract_path(@contract), notice: (connection ? "Saved." : nil)
    end

    def update_connection_later_contracts
      connection = @contract.connections.connected.first
      choice = params[:later_contracts].to_s.presence_in(ContractConnection::LATER_CONTRACTS)
      ContractConnections.choose_later_contracts!(connection, choice) if connection && choice
      redirect_to manage_contract_path(@contract), notice: (connection && choice ? "Saved." : nil)
    end

    # The organization's "no" to a contractor's request about a date: the date
    # stays as it is, with a note. (Its "yes" is an amendment; the request
    # closes itself when the date changes.)
    def keep_date_request
      date_request = @contract.date_requests.find(params[:request_id])
      if date_request.open?
        ContractDateRequests.keep!(date_request, user: Current.user, note: params[:answer_note])
        redirect_to manage_contract_path(@contract), notice: "#{@contract.contractor_name} has been notified."
      else
        redirect_to manage_contract_path(@contract), notice: "That request was already answered."
      end
    end

    def create
      @contract = Current.organization.contracts.build(contract_params)

      if @contract.save
        redirect_to contractor_contract_wizard_path(@contract), notice: "Contract draft created."
      else
        render :new, status: :unprocessable_content
      end
    end

    def update
      if @contract.update(contract_params)
        redirect_to manage_contract_path(@contract), notice: "Contract updated."
      else
        render :edit, status: :unprocessable_content
      end
    end

    def destroy
      # Only allow destroying cancelled contracts
      unless @contract.status_cancelled?
        redirect_to manage_contract_path(@contract), alert: "Only cancelled contracts can be deleted."
        return
      end

      # Remove this contract's shows; only delete the production if nothing else uses it.
      detach_and_maybe_delete_production(@contract)

      @contract.destroy
      redirect_to manage_contracts_path, notice: "Contract and all associated data permanently deleted."
    end

    def reopen
      if @contract.reopen!
        redirect_to amend_bookings_manage_contract_path(@contract),
          notice: "Contract reopened. Add your new dates, then review to apply your changes."
      else
        redirect_to manage_contract_path(@contract), alert: "Could not reopen this contract."
      end
    end

    def cancel
      # GET action - show cancellation page
      @shows = @contract.contract_shows.order(:date_and_time).to_a
      @pending_payments = @contract.contract_payments.where(status: "pending")
      @pending_total = @pending_payments.sum(:amount)
      # Tickets people hold and staff scheduled on the dates still to come:
      # said, never acted on (ContractDateRemovalImpact).
      @removal_impact = cancel_removal_impact
    end

    def process_cancel
      # POST action - actually cancel the contract
      settlement_type = params[:settlement_type] || "cancel_all"
      cancellation_fee = params[:cancellation_fee].to_f
      # Read before the shows go, or their tickets and shifts can't be found.
      impact = cancel_removal_impact

      transaction_success = @contract.transaction do
        # Handle settlement
        case settlement_type
        when "pay_remaining"
          # Keep pending payments as is - they still need to be paid
        when "flat_fee"
          # Cancel existing pending payments and create a cancellation fee payment
          @contract.contract_payments.where(status: "pending").update_all(status: "cancelled")
          if cancellation_fee > 0
            @contract.contract_payments.create!(
              description: "Cancellation Fee",
              amount: cancellation_fee,
              direction: "incoming",
              due_date: Date.current + 7.days,
              status: "pending"
            )
          end
        when "cancel_all"
          # Cancel all pending payments
          @contract.contract_payments.where(status: "pending").update_all(status: "cancelled")
        end

        # Remove this contract's shows (leave a shared production intact).
        detach_and_maybe_delete_production(@contract)

        # Mark contract as cancelled
        @contract.update!(
          status: :cancelled,
          cancelled_at: Time.current
        )
      end
      remember_date_removal_follow_up!(impact) if transaction_success && impact

      if transaction_success && impact&.any?
        # What's left to do is listed on the contract's own page.
        redirect_to manage_contract_path(@contract),
                    notice: "Contract cancelled and events deleted. Below is what's left for you to do."
      elsif transaction_success
        redirect_to manage_contracts_path, notice: "Contract cancelled and events deleted."
      else
        redirect_to manage_contract_path(@contract), alert: "Could not cancel contract."
      end
    end

    # ==================== AMEND CONTRACT FLOW ====================

    # Amending splits in two, because they're different jobs with different
    # risks. Changing dates shouldn't drag the deal's whole payment schedule
    # through a regeneration — that's how a settled date ends up with a second
    # payment.
    def amend_choose
    end

    # Name, tagline and description only: what the production is called and
    # how its ticket page and public listing describe it. The contract's dates, money
    # and signed paperwork stay as they are, so there's nothing to re-sign.
    def amend_basics
      return redirect_to(manage_contract_path(@contract), alert: "This contract has no production yet.") unless @contract.production

      @production_name = @contract.production.name
      @tagline = @contract.production.tagline
      @description = @contract.production.description
    end

    def apply_amend_basics
      production = @contract.production
      return redirect_to(manage_contract_path(@contract), alert: "This contract has no production yet.") unless production

      @production_name = params[:production_name].to_s.strip
      @tagline = params[:tagline].to_s.squish
      @description = params[:description].to_s

      if @production_name.blank?
        @error = "Give the production a name."
        return render :amend_basics, status: :unprocessable_content
      end

      old_name = production.name
      renamed = @production_name != old_name
      # Rich text: emptied counts as a change only when there were words, and
      # the same words typed again (the editor's own HTML round-tripped) don't.
      # (Content#blank? looks at the HTML, where an emptied editor still has a
      # <div><br></div>, so ask the plain words.)
      incoming = ActionText::Content.new(@description)
      current = production.description.body || ActionText::Content.new("")
      emptied = incoming.to_plain_text.blank?
      described = emptied ? current.to_plain_text.present? : incoming.to_html != current.to_html
      # A form sent without the tagline field leaves the tagline alone.
      retagged = params.key?(:tagline) && @tagline != production.tagline.to_s

      unless renamed || described || retagged
        redirect_to manage_contract_path(@contract), notice: "Nothing to change."
        return
      end

      @contract.transaction do
        production.update!({ name: @production_name, description: (emptied ? "" : @description) }.merge(retagged ? { tagline: @tagline } : {}))
        if renamed
          @contract.update!(production_name: @production_name)
          # Its other contracts that still carry the old name follow it.
          production.contracts.where.not(id: @contract.id).where(production_name: old_name)
                    .update_all(production_name: @production_name, updated_at: Time.current)
        end
      end

      notice = if renamed && described
        "Renamed to #{@production_name}, with its new description."
      elsif renamed
        "Renamed to #{@production_name}."
      elsif described
        "Updated the description."
      else
        "Updated the tagline."
      end
      redirect_to manage_contract_path(@contract), notice: notice
    rescue ActiveRecord::RecordInvalid => e
      @error = e.record.errors.full_messages.to_sentence
      render :amend_basics, status: :unprocessable_content
    end

    # Who's on the contract besides the contractor (contract people,
    # docs/contract_people_plan.md): the people on the contractor's side who
    # see its dates, sales and money on My. Takes effect at once; nothing on
    # the signed contract moves.
    def amend_people
      load_contract_people
    end

    def add_amend_person
      result = if params[:person_id].present?
        person = find_person_for_attach(params[:person_id])
        ContractPeopleAdder.add!(@contract, by: Current.user, person: person) if person
      elsif params[:email].present?
        ContractPeopleAdder.add!(@contract, by: Current.user, email: params[:email], name: params[:name])
      end
      return redirect_to(amend_people_manage_contract_path(@contract), alert: "Pick someone, or enter their name and email.") unless result

      notice = case result.outcome
      when :added then "#{result.name} is on the contract."
      when :invited then "Invited #{result.name}. They're on the contract once they accept."
      else "#{result.name} is already on it."
      end
      redirect_to amend_people_manage_contract_path(@contract), notice: notice
    rescue ArgumentError
      redirect_to amend_people_manage_contract_path(@contract), alert: "Pick someone, or enter their name and email."
    end

    def remove_amend_person
      if params[:person_id].present?
        @contract.contract_people.find_by(person_id: params[:person_id])&.destroy
      elsif params[:invitation_id].present?
        TeamInvitation.find_by(id: params[:invitation_id], contract_id: @contract.id, accepted_at: nil)&.destroy
      end
      redirect_to amend_people_manage_contract_path(@contract)
    end

    # Dates only: add, remove or move events. The deal is not touched.
    def amend_dates
      @rentals = @contract.space_rentals.includes(:location, :location_space).order(:starts_at)
      @shows_by_rental = @contract.production&.shows&.where(space_rental_id: @rentals.map(&:id))&.index_by(&:space_rental_id) || {}
      @locations = Current.organization.locations.pickable(@rentals.map(&:location_id)).includes(:location_spaces)
      # Opened from a contractor's request about a date: its row starts on
      # what they asked for (ContractDateRequests.amend_prefill).
      @date_request = @contract.date_requests.waiting.includes(:organization, show: :space_rental).find_by(id: params[:request]) if params[:request].present?
      @prefill = ContractDateRequests.amend_prefill(@date_request)
    end

    # Show the plan before touching anything: the same params apply_amend_dates
    # takes, read back as what would happen. Confirming re-posts them untouched.
    def review_amend_dates
      changes = params[:dates].is_a?(ActionController::Parameters) ? params[:dates].to_unsafe_h : {}
      shows_by_rental = @contract.production&.shows&.where(space_rental_id: changes.keys)&.index_by(&:space_rental_id) || {}

      @planned = @contract.space_rentals.where(id: changes.keys).order(:starts_at).filter_map do |rental|
        change = changes[rental.id.to_s] || {}
        case change["action"]
        when "remove"
          show = shows_by_rental[rental.id]
          settled = ContractDateChanges.settled_for?(contract: @contract, rental: rental, shows: [ show ].compact) ||
                    ContractDateChanges.tickets_held?([ show ].compact)
          payments = @contract.contract_payments.select { |p| p.show_id == show&.id || p.due_date == rental.starts_at.to_date }
          pending = payments.select { |p| p.status_pending? && !p.in_payout_run? }
          { rental: rental, action: settled ? :cancel : :remove, pending: pending }
        when "move"
          times = ContractDateChanges.times_from(rental, change)
          next unless times

          { rental: rental, action: :move, times: times, new_starts_at: times[:starts_at], new_ends_at: times[:ends_at] }
        end
      end

      redirect_to amend_dates_manage_contract_path(@contract), notice: "No date changes to make." and return if @planned.empty?

      @unchanged_count = @contract.space_rentals.count - @planned.size
      # Tickets people hold and staff scheduled on the dates coming off — only
      # said, never acted on (ContractDateRemovalImpact).
      removing = @planned.reject { |p| p[:action] == :move }.map { |p| p[:rental] }
      @removal_impact = ContractDateRemovalImpact.for_rentals(@contract, removing) if removing.any?
    end

    # Apply date changes: params[:dates] is { rental_id => { action:, starts_at:, ends_at: } }
    # where action is "keep", "remove" or "move".
    def apply_amend_dates
      changes = params[:dates].is_a?(ActionController::Parameters) ? params[:dates].to_unsafe_h : {}
      removed = []
      moved = []
      kept_paid = []
      # Read before anything goes: once a date is removed its tickets and
      # shifts can't be found from it any more.
      removing = @contract.space_rentals.where(id: changes.select { |_, c| c.is_a?(Hash) && c["action"] == "remove" }.keys).to_a
      impact = ContractDateRemovalImpact.for_rentals(@contract, removing) if removing.any?

      @contract.transaction do
        @contract.space_rentals.where(id: changes.keys).find_each do |rental|
          change = changes[rental.id.to_s] || {}
          case change["action"]
          when "remove"
            result = ContractDateChanges.remove!(contract: @contract, rental: rental)
            result[:settled] ? kept_paid << result[:label] : removed << result[:label]
          when "move"
            times = ContractDateChanges.times_from(rental, change)
            next unless times

            moved << ContractDateChanges.retime!(contract: @contract, rental: rental, **times)
          end
        end

        @contract.refresh_dates_from_rentals!
        remember_date_removal_follow_up!(impact) if impact
      end

      redirect_to manage_contract_path(@contract), notice: date_change_notice(removed, moved, kept_paid)
    rescue ActiveRecord::RecordNotDestroyed => e
      redirect_to amend_dates_manage_contract_path(@contract),
                  alert: "Couldn't remove that date, so nothing changed: #{e.record.try(:destroy_refusal_message).presence || e.message}"
    rescue ActiveRecord::RecordInvalid => e
      redirect_to amend_dates_manage_contract_path(@contract), alert: "Couldn't change those dates: #{e.message}"
    end

    # "Done with this list": the manager has dealt with it some other way.
    def dismiss_date_removal_follow_up
      key = ContractDateRemovalImpact::FOLLOW_UP_KEY
      @contract.update!(draft_data: @contract.draft_data.except(key)) if @contract.draft_data.key?(key)
      redirect_to manage_contract_path(@contract)
    end

    # Room only: the same nights, the same deal, a different space at the same
    # venue. The contract names the venue, so this needs no new paper.
    def amend_space
      load_space_amendment
    end

    # Apply room changes: params[:spaces] is { rental_id => location_space_id },
    # where blank means the whole venue. Anything left on its current room is a
    # no-op, so only what actually changed is touched.
    def apply_amend_space
      load_space_amendment
      @selected = submitted_space_selection
      changed = @rentals.select { |r| @selected.key?(r.id) && @selected[r.id] != r.location_space_id }

      if changed.empty?
        redirect_to manage_contract_path(@contract), notice: "No room changes to make."
        return
      end

      unless params[:force] == "1"
        @conflicts = changed.filter_map do |rental|
          reasons = ContractDateChanges.space_conflicts(rental: rental, location_space_id: @selected[rental.id])
          next if reasons.empty?

          { rental: rental, space_name: space_name_for(rental.location_id, @selected[rental.id]), reasons: reasons }
        end

        return render :amend_space, status: :unprocessable_content if @conflicts.any?
      end

      moved = []
      @contract.transaction do
        changed.each do |rental|
          moved << ContractDateChanges.change_space!(contract: @contract, rental: rental,
                                                    location_space_id: @selected[rental.id])
        end
      end

      redirect_to manage_contract_path(@contract), notice: room_change_notice(moved)
    rescue ActiveRecord::RecordInvalid => e
      redirect_to amend_space_manage_contract_path(@contract), alert: "Couldn't change those rooms: #{e.message}"
    end

    # Services and prices only: which services each date gets and what they
    # cost, on the dates not settled yet (settled ones keep what they had). The
    # deal stays as it is; pending payments are re-billed to match.
    def amend_services
      @services_change = ContractServicesChange.new(@contract)
      staged = @contract.draft_data["services_change"]
      @service_options = Current.organization.house_services.offered_on_contracts.ordered.includes(:house_roles)
      # Staged edits, with every settled date put back the way the contract has it.
      @existing_services = staged ? @services_change.merge(staged["services"]) : @contract.draft_services
      @reason = staged&.dig("reason")
      @bookings = @services_change.bookings
      @settled = @services_change.settled_times
    end

    def stage_amend_services
      change = ContractServicesChange.new(@contract)
      lines = change.merge(Contract.normalize_service_rows(params[:services]))
      @contract.update!(draft_data: @contract.draft_data.merge(
        "services_change" => { "services" => lines, "reason" => params[:reason].to_s.strip }
      ))
      redirect_to review_amend_services_manage_contract_path(@contract)
    end

    def review_amend_services
      staged = @contract.draft_data["services_change"]
      return redirect_to(amend_services_manage_contract_path(@contract)) unless staged

      @services_change = ContractServicesChange.new(@contract)
      @lines = @services_change.merge(staged["services"])
      @changes = @services_change.changes(@lines)
      @reason = staged["reason"]
      # Who's scheduled to do a service this takes off a date: those shifts
      # come off the schedule with it, once the manager has said so.
      @staff_impact = ContractServiceStaffImpact.new(@contract, @lines) if @changes.any?
    end

    def apply_amend_services
      if @contract.signing_out_for_signature? || @contract.amendment_pending?
        redirect_to manage_contract_path(@contract),
                    alert: "There's an amendment waiting to be signed. Withdraw it before changing services." and return
      end
      staged = @contract.draft_data["services_change"]
      return redirect_to(amend_services_manage_contract_path(@contract)) unless staged

      change = ContractServicesChange.new(@contract)
      lines = change.merge(staged["services"])
      if change.changes(lines).empty?
        @contract.update!(draft_data: @contract.draft_data.except("services_change"))
        redirect_to manage_contract_path(@contract), notice: "No changes to services or prices." and return
      end

      # Read before the services change: afterwards nothing says which shifts
      # were there for the ones taken off.
      staff = ContractServiceStaffImpact.new(@contract, lines)
      unless staff_removal_confirmed?(staff)
        redirect_to review_amend_services_manage_contract_path(@contract), alert: STAFF_REMOVAL_ALERT and return
      end

      version = nil
      unscheduled = []
      @contract.transaction do
        version = change.apply!(staged["services"], reason: params[:reason].presence || staged["reason"], user: Current.user)
        unscheduled = staff.unschedule!
      end
      GenerateContractPdfJob.perform_later(@contract.id, version.id)
      redirect_to manage_contract_path(@contract),
                  notice: [ "Services and prices changed, recorded as #{version.label}.", staff_removal_notice(unscheduled) ].compact.join(" ")
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotDestroyed => e
      redirect_to review_amend_services_manage_contract_path(@contract), alert: "Couldn't change the services: #{e.message}"
    end

    # Cut the version this amendment produced. Only e-sign contracts can be
    # asked to re-sign; an offline one has no signature machinery to re-engage,
    # so it's always recorded as an internal correction.
    def cut_amendment_version!
      @contract.ensure_baseline_version!(created_by: Current.user)
      needs_signature = @contract.signing_mode_esign? && params[:requires_signature] == "1"

      @contract.cut_version!(
        requires_signature: needs_signature,
        created_by: Current.user,
        change_summary: amendment_change_summary
      )
    end

    def amendment_change_summary
      parts = []
      parts << "financials" if @amend_data.key?("payment_structure") || @amend_data.key?("payment_config")
      parts << "ticketing" if @amend_data.key?("ticketing")
      parts << "services" if @amend_data.key?("services")
      parts << "date terms" if amended_date_term_changes.any?
      parts << "dates" if (@amend_data["new_bookings"] || []).any? || (@amend_data["removed_rental_ids"] || []).any? ||
                          (@amend_data["moved_rentals"] || {}).any?
      parts.any? ? "Amended #{parts.to_sentence}" : "Amended"
    end

    # Plain English for what just happened to the dates.
    def date_change_notice(removed, moved, kept_paid)
      parts = []
      parts << "Removed #{removed.to_sentence}" if removed.any?
      parts << "Moved #{moved.to_sentence}" if moved.any?
      parts << "Cancelled #{kept_paid.to_sentence} and released the room — it was already settled or has ticket buyers, so it stays on the calendar as cancelled" if kept_paid.any?
      parts.any? ? "#{parts.join('. ')}." : "No date changes to make."
    end
    helper_method :date_change_notice

    # Step 1: Amend Bookings
    def amend_bookings
      @existing_rentals = @contract.space_rentals.includes(:location, :location_space, :shows).order(:starts_at)
      # Archived locations are out of the picker, except the ones this
      # contract's dates already use.
      @locations = Current.organization.locations
                          .pickable(@existing_rentals.map(&:location_id), Location.ids_named_in(@contract.draft_data))
                          .includes(:location_spaces)

      # Get amend_data from contract (stored in draft_data["amend"])
      @amend_data = @contract.amend_data
      @amend_data["booking_rules"] ||= {}
      @amend_data["new_bookings"] ||= []
      @amend_data["removed_rental_ids"] ||= []
    end

    def save_amend_bookings
      booking_mode = params[:booking_mode] || "single"

      Rails.logger.info "[AMEND] save_amend_bookings called"
      Rails.logger.info "[AMEND] booking_mode: #{booking_mode}"
      Rails.logger.info "[AMEND] booking_rules_json: #{params[:booking_rules_json]}"
      Rails.logger.info "[AMEND] removed_rental_ids: #{params[:removed_rental_ids]}"

      if params[:booking_rules_json].present?
        rules_array = JSON.parse(params[:booking_rules_json]) rescue []
        booking_rules = { "rules" => rules_array, "booking_mode" => booking_mode }
      else
        booking_rules = {}
      end

      Rails.logger.info "[AMEND] parsed booking_rules: #{booking_rules}"

      removed_rental_ids = params[:removed_rental_ids].present? ? JSON.parse(params[:removed_rental_ids]) : []
      moved_rentals = submitted_moves(removed_rental_ids)

      # Generate new bookings from rules
      new_bookings = generate_bookings_from_rules(booking_rules)

      Rails.logger.info "[AMEND] generated new_bookings: #{new_bookings.count} bookings"
      Rails.logger.info "[AMEND] new_bookings sample: #{new_bookings.first(3)}"

      # Store in contract's amend_data (persisted to database)
      existing_amend = @contract.amend_data
      @contract.update_amend_data(existing_amend.merge(
        "booking_rules" => booking_rules,
        "new_bookings" => new_bookings,
        "removed_rental_ids" => removed_rental_ids,
        "moved_rentals" => moved_rentals
      ))

      Rails.logger.info "[AMEND] amend_data saved for contract #{@contract.id}"

      redirect_to amend_events_manage_contract_path(@contract)
    end

    # Step 2: Review Events (full list with changes)
    def amend_events
      @amend_data = @contract.amend_data
      @existing_rentals = @contract.space_rentals.includes(:location, :location_space, :shows).order(:starts_at)

      @new_bookings = @amend_data["new_bookings"] || []
      @removed_rental_ids = @amend_data["removed_rental_ids"] || []

      # Separate existing rentals into kept and removed
      @rentals_to_remove = @existing_rentals.select { |r| @removed_rental_ids.include?(r.id) }
      # Tickets people hold and staff scheduled on those dates: said, never
      # acted on (ContractDateRemovalImpact).
      @removal_impact = ContractDateRemovalImpact.for_rentals(@contract, @rentals_to_remove) if @rentals_to_remove.any?
      @remaining_rentals = @existing_rentals.reject { |r| @removed_rental_ids.include?(r.id) }
      @moves = staged_moves(@amend_data, @existing_rentals)

      @locations = Current.organization.locations.includes(:location_spaces)
      @locations_map = @locations.index_by(&:id)
      @spaces_map = @locations.flat_map(&:location_spaces).index_by(&:id)

      # Build a unified list of all events for display
      @all_events_after = build_unified_event_list(@remaining_rentals, @new_bookings, @locations_map, @spaces_map, @moves)
    end

    # Step 3: Tickets — the same one question as a new contract's Tickets
    # step (where people get tickets for these nights), before the money.
    # Seeded from the contract as it stands, or from what's staged.
    def amend_tickets
      load_amend_tickets
    end

    def save_amend_tickets
      answer = ContractTicketsAnswer.from_params(
        answer: params[:tickets_answer], ticketing_json: params[:ticketing], open_sales: params[:open_sales],
        url: params[:tickets_answer] == "contractor" ? params[:contractor_url] : params[:elsewhere_url]
      )
      if (problem = answer.problem(Current.organization))
        load_amend_tickets(answer)
        @tickets_problem = problem
        flash.now[:alert] = problem
        render :amend_tickets, status: :unprocessable_content
        return
      end

      # Only what changed is staged, so an amendment that never touched the
      # tickets doesn't read as one that did.
      staged = @contract.amend_data
      current = staged_tickets_answer
      config = staged_amend_payment_config
      if answer.who_sells != current.who_sells || answer.contractor_url != current.contractor_url
        config = answer.merge_into(config)
        # A different seller turns a split's payments the other way: the
        # deal has to be saved again on Financials before this is applied.
        config["deal_needs_review"] = true if answer.who_sells != current.who_sells
        staged = staged.merge("payment_config" => config)
      end
      staged = staged.merge("ticketing" => answer.ticketing) unless same_tickets?(answer, current)
      if answer.cocoscout?
        shares = params[:shares_ticket_sales] != "0"
        staged = shares == @contract.shares_ticket_sales ? staged.except("shares_ticket_sales") : staged.merge("shares_ticket_sales" => shares)
      end
      @contract.update_amend_data(staged)
      redirect_to amend_payments_manage_contract_path(@contract)
    end

    # Step 4: The deal — the same Financials editor as the create wizard
    # (settlement, the generated payment list, add-a-payment, how they may
    # pay us). Seeded from the contract's current config and payments (or the
    # staged edits if you've been here before), applied on Confirm.
    def amend_payments
      @amend_data = @contract.amend_data
      @tickets_answer = staged_tickets_answer
      @who_sells = @tickets_answer.who_sells.to_s

      @existing_payment_structure = @amend_data["payment_structure"].presence || @contract.draft_payment_structure
      @existing_payment_config = @amend_data["payment_config"].presence || @contract.draft_payment_config
      @existing_payments = @amend_data["payments"].presence || @contract.draft_payments

      offline = Array(@existing_payment_config["accepted_payment_methods"]) - [ "online" ]
      @offline_payment_methods = offline.presence || @contract.offline_payment_methods

      @deal_problem = @contract.deal_tickets_problem(config: @existing_payment_config, structure: @existing_payment_structure,
                                                     who: @tickets_answer.who_sells)

      # The per-event count reflects the schedule after this amendment's add/removes.
      @bookings = effective_amend_bookings
      @bookings_count = @bookings.count
    end

    def save_amend_payments
      payments_data = params[:payments].present? ? JSON.parse(params[:payments]) : []
      payment_structure = params[:payment_structure].presence || "flat_fee"
      payment_config = params[:payment_config].present? ? JSON.parse(params[:payment_config]) : {}

      # Who sells the tickets, and their link, are the Tickets step's: kept
      # as it left them, whatever this form sent. A split needs tickets, and
      # tickets minus our fee needs us selling them.
      tickets = staged_tickets_answer
      payment_config.delete("deal_needs_review") # saving the deal is what settles it
      payment_config["who_sells_tickets"] = tickets.who_sells
      payment_config["contractor_tickets_url"] = tickets.contractor_url
      if (problem = @contract.deal_tickets_problem(config: payment_config, structure: payment_structure, who: tickets.who_sells))
        return redirect_to(amend_payments_manage_contract_path(@contract), alert: problem)
      end
      payment_config["settlement_basis"] = settlement_basis_for(payment_structure, payment_config)

      # How they may pay us — online always, plus whatever offline methods are ticked.
      offline = Array(params[:offline_payment_methods]) & Contract::OFFLINE_PAYMENT_METHODS
      payment_config["accepted_payment_methods"] = [ "online" ] + offline
      # Non-ticketed events with their own rate (a rehearsal fee).
      payment_config["event_rates"] = Contract.normalize_event_rates(params[:event_rates] || {})
      # Paid in a few payments: a date each, percents adding up to all of it.
      payment_config["per_event_installments"] = Contract.normalize_plan_parts(payment_config["per_event_installments"])

      # Stamp every payment with the derived direction so the four cases can't
      # produce a wrong-way payment.
      direction = derived_settlement_direction(payment_structure, payment_config)
      payments_data = payments_data.map { |p| p["extra"] ? p : p.merge("direction" => direction) }

      existing_amend = @contract.amend_data
      @contract.update_amend_data(existing_amend.merge(
        "payment_structure" => payment_structure,
        "payment_config" => payment_config,
        "payments" => payments_data
      ))

      # Then every date, and what the deal means for it (Review the dates).
      redirect_to amend_review_dates_manage_contract_path(@contract)
    end

    # Financials' second screen, as in a new contract: every date as it'll be
    # after this amendment, with its terms. One show's split or one
    # rehearsal's rate changes here; it lands on the show when applied.
    def amend_review_dates
      @bookings = effective_amend_bookings.sort_by { |b| b["starts_at"].to_s }
      @terms_contract = @contract.amend_terms_view(@bookings)
      # A settled date keeps its terms: the money for it has already moved.
      @settled = ContractServicesChange.new(@contract).settled_times
      locations = Current.organization.locations.includes(:location_spaces)
      @locations_map = locations.index_by(&:id)
      @spaces_map = locations.flat_map(&:location_spaces).index_by(&:id)
    end

    # dates[] are the dates' starts_at, values[event_type] the new figure for
    # each kind among them (blank is the deal's), note beside them all.
    def save_amend_review_dates
      bookings = effective_amend_bookings
      view = @contract.amend_terms_view(bookings)
      settled = ContractServicesChange.new(@contract).settled_times.map(&:to_i).to_set
      dates = Array(params[:dates]).compact_blank.reject { |d| settled.include?(ContractServicesChange.time_key(d)) }
      types = bookings.to_h { |b| [ b["starts_at"].to_s, b["event_type"].presence || "show" ] }
      terms = view.draft_date_terms
      saved = 0
      params.fetch(:values, {}).each do |type, value|
        field = view.date_term_field(type)
        picked = dates.select { |d| types[d] == type }
        next unless field && picked.any?

        view.draft_data["payment_config"]["date_terms"] = terms
        terms = view.next_date_terms(picked, value: value, note: params[:note], field: field, whole: params.dig(:units, type) == "date")
        saved += picked.size
      end
      @contract.update_amend_data(@contract.amend_data.merge("date_terms" => terms)) if saved.positive?
      redirect_to amend_review_dates_manage_contract_path(@contract),
                  notice: saved.zero? ? "Nothing to change on those dates." : "#{helpers.pluralize(saved, 'date')} saved."
    end

    def finish_amend_review_dates
      redirect_to amend_ticketing_tech_manage_contract_path(@contract)
    end

    # Step 5: Services — catalog line items that become billable payments,
    # reconciled on apply. Staged in amend_data. (The address still says
    # ticketing_tech: tickets used to share this step, and have their own
    # now, amend_tickets.)
    def amend_ticketing_tech
      @amend_data = @contract.amend_data
      @service_options = Current.organization.house_services.offered_on_contracts.ordered.includes(:house_roles)
      @existing_services = @amend_data["services"] || @contract.draft_services
      # The contract's live dates as amended so far: surviving rentals plus any
      # dates added in the schedule step — per-event services pick from these.
      # (Never the creation wizard's draft bookings; those go stale the moment
      # an amendment touches the schedule.)
      @bookings = effective_amend_bookings
      # Settled dates are locked here too, the same as Change services and prices.
      @settled = ContractServicesChange.new(@contract).settled_times
    end

    def save_amend_ticketing_tech
      # Same parser as the wizard — this path used to hand-roll the hash and
      # silently dropped the settlement choice on every amendment.
      # Settled dates aren't posted (they're locked); they keep what they had.
      services = ContractServicesChange.new(@contract).merge(Contract.normalize_service_rows(params[:services]))

      existing_amend = @contract.amend_data
      @contract.update_amend_data(existing_amend.merge("services" => services))

      redirect_to amend_review_manage_contract_path(@contract)
    end

    # Step 4: Review Amendments
    def amend_review
      @amend_data = @contract.amend_data
      @new_bookings = @amend_data["new_bookings"] || []
      @removed_rental_ids = @amend_data["removed_rental_ids"] || []

      @existing_rentals = @contract.space_rentals.includes(:location, :location_space, :shows).order(:starts_at)
      @existing_payments = @contract.contract_payments.order(:due_date)

      @locations = Current.organization.locations.includes(:location_spaces)
      @locations_map = @locations.index_by(&:id)
      @spaces_map = @locations.flat_map(&:location_spaces).index_by(&:id)

      # Calculate summary
      @rentals_to_remove = @existing_rentals.select { |r| @removed_rental_ids.include?(r.id) }
      # Tickets people hold and staff scheduled on those dates: said, never
      # acted on (ContractDateRemovalImpact).
      @removal_impact = ContractDateRemovalImpact.for_rentals(@contract, @rentals_to_remove) if @rentals_to_remove.any?
      @moves = staged_moves(@amend_data, @existing_rentals)

      # Financials: the deal config and/or payment list changed. Staged only if
      # the user visited that step; compared against the contract's live values.
      @financials_changed =
        (@amend_data.key?("payment_structure") && @amend_data["payment_structure"] != @contract.draft_payment_structure) ||
        (@amend_data.key?("payment_config") && @amend_data["payment_config"] != @contract.draft_payment_config) ||
        (@amend_data.key?("payments") && @amend_data["payments"] != @contract.draft_payments)

      # Real scheduling conflicts the new events would create (same room, same
      # time) — surfaced for explicit acknowledgement before applying.
      @conflicts = detect_amend_conflicts(@new_bookings, @removed_rental_ids)

      # Ticketing & services: staged values (present only if the user visited that
      # step), compared against the contract's current values for the summary.
      @ticketing_changed = (@amend_data.key?("ticketing") && @amend_data["ticketing"] != @contract.draft_ticketing) ||
                           (@amend_data.key?("shares_ticket_sales") && @amend_data["shares_ticket_sales"] != @contract.shares_ticket_sales) ||
                           staged_tickets_answer.answer != @contract.tickets_answer.answer
      @tickets_answer = staged_tickets_answer
      @tickets_shares = @amend_data.key?("shares_ticket_sales") ? @amend_data["shares_ticket_sales"] : @contract.shares_ticket_sales
      @deal_problem = @contract.deal_tickets_problem(config: staged_amend_payment_config,
                                                     structure: @amend_data["payment_structure"].presence || @contract.draft_payment_structure,
                                                     who: @tickets_answer.who_sells)
      @services_changed = @amend_data.key?("services") && @amend_data["services"] != @contract.draft_services
      @new_ticketing = @amend_data["ticketing"] if @ticketing_changed
      @new_services = @amend_data["services"] if @services_changed
      # Who's scheduled to do a service this takes off a date: those shifts
      # come off the schedule when the amendment takes effect.
      @staff_impact = amendment_staff_impact if @services_changed

      # Production name change (blank means "no change" — we never wipe the name).
      staged_name = @amend_data["production_name"].to_s.strip
      @production_name_changed = staged_name.present? && staged_name != @contract.production_name.to_s
      @new_production_name = staged_name if @production_name_changed

      # Dates with terms of their own, as staged against what the shows have.
      @date_term_changes = amended_date_term_changes
      @amend_bookings = effective_amend_bookings

      @has_changes = @new_bookings.any? || @removed_rental_ids.any? || @moves.any? || @financials_changed ||
                     @ticketing_changed || @services_changed || @production_name_changed || @date_term_changes.any?
    end

    def apply_amendments
      if @contract.signing_out_for_signature?
        redirect_to manage_contract_path(@contract),
                    alert: "Revoke the outstanding signature request before amending this contract." and return
      end
      if @contract.amendment_pending?
        redirect_to manage_contract_path(@contract),
                    alert: "There's already an amendment waiting to be signed. Withdraw it before starting another." and return
      end

      @amend_data = @contract.amend_data
      # A deal that no longer fits the Tickets answer goes back to Financials.
      problem = @contract.deal_tickets_problem(config: staged_amend_payment_config,
                                               structure: @amend_data["payment_structure"].presence || @contract.draft_payment_structure,
                                               who: staged_tickets_answer.who_sells)
      return redirect_to(amend_payments_manage_contract_path(@contract), alert: problem) if problem

      # The shifts the manager has just agreed come off the schedule ride with
      # the amendment, so they go when it takes effect: now, or once it's signed.
      if @amend_data.key?("services")
        staff = amendment_staff_impact
        unless staff_removal_confirmed?(staff)
          redirect_to amend_review_manage_contract_path(@contract), alert: STAFF_REMOVAL_ALERT and return
        end
        @amend_data = @amend_data.except("unschedule_shift_ids")
        @amend_data = @amend_data.merge("unschedule_shift_ids" => staff.shift_ids) if staff.shift_ids.any?
        @contract.update_amend_data(@amend_data)
      end
      force_overlap = params[:force_overlap] == "1"
      # E-sign contracts default to needing a signature; an offline one has no
      # signing machinery, so it can only ever be an internal correction.
      needs_signature = @contract.signing_mode_esign? &&
                        @contract.contract_versions.any? &&
                        params[:requires_signature] != "0"

      if needs_signature
        stage_amendment_for_signature!(force_overlap)
      else
        apply_amendment_now!(force_overlap)
      end
    rescue Contract::TicketsSoldError => e
      redirect_to amend_review_manage_contract_path(@contract), alert: e.message
    rescue ActiveRecord::RecordNotDestroyed => e
      redirect_to amend_review_manage_contract_path(@contract),
                  alert: "Couldn't remove one of the nights, so nothing changed: #{e.record.try(:destroy_refusal_message).presence || e.message}"
    rescue ActiveRecord::RecordInvalid => e
      redirect_to amend_review_manage_contract_path(@contract), alert: "Could not apply amendments: #{e.message}"
    end

    private

    STAFF_REMOVAL_ALERT = "People are scheduled for a service this takes off. Check who's listed, tick the box, then apply."

    # Nobody's on a shift this takes off the schedule, or the manager ticked
    # the box under the very list of them that stands now.
    def staff_removal_confirmed?(impact)
      !impact.people? || (params[:staff_acknowledged] == "1" && params[:staff_token].to_s == impact.token)
    end

    # "Booth Tech, Fri Nov 13 came off the schedule." for the flash.
    def staff_removal_notice(lines)
      return nil if lines.empty?

      people = lines.flat_map { |line| line.people.map(&:id) }.uniq.size
      shifts = "#{helpers.pluralize(lines.size, 'shift')} came off the schedule"
      people.zero? ? "#{shifts}." : "#{shifts} (#{helpers.pluralize(people, 'person')})."
    end

    # The full amendment's services against the contract's, leaving out the
    # dates it removes or moves (the date steps speak for those).
    def amendment_staff_impact
      skip = Array(@amend_data["removed_rental_ids"]) + (@amend_data["moved_rentals"] || {}).keys
      ContractServiceStaffImpact.new(@contract, @amend_data["services"], skip_rental_ids: skip)
    end

    # Cancelling takes every date away; the ones still to come are those
    # anyone could hold a ticket for or be scheduled to work.
    def cancel_removal_impact
      upcoming = @contract.contract_shows.where(date_and_time: Time.current..).to_a
      ContractDateRemovalImpact.for_shows(@contract, upcoming) if upcoming.any?
    end

    # What the dates just removed left to do, kept on the contract so its page
    # can list it (read live, so each line goes once it's fixed). Replaces any
    # earlier list's dates that are already done; adds to the rest.
    def remember_date_removal_follow_up!(impact)
      key = ContractDateRemovalImpact::FOLLOW_UP_KEY
      still_open = ContractDateRemovalImpact.follow_up(@contract).affected.map(&:label)
      earlier = Array(@contract.draft_data[key]).select { |s| still_open.include?(s["label"]) }
      list = earlier + impact.to_follow_up
      return if list.empty? && !@contract.draft_data.key?(key)

      @contract.update!(draft_data: list.empty? ? @contract.draft_data.except(key) : @contract.draft_data.merge(key => list))
    end

    # The hub's "in motion" list, in the order they want attention: a payment
    # overdue (whatever month it fell in), then waiting on a signature (out for
    # signature, ready to send, an amendment staged), then drafts newest first,
    # then contracts signed or activated within RECENTLY_SIGNED_WINDOW, newest
    # first. @in_motion_badges carries the per-contract state label for the
    # active ones (drafts badge themselves).
    # The contract's upcoming dates plus the rooms each of their venues offers.
    # A night that's already happened was in the room it was in — moving it now
    # would only rewrite history, so it isn't offered (and, since the POST reads
    # the same list, can't be posted either).
    #
    # The spaces come off the contract's own rentals, so nothing here can be
    # pointed at another org's venue by a crafted id.
    def load_contract_people
      @contract_people = @contract.contract_people.includes(:person).order(:created_at)
      @people_invitations = TeamInvitation.where(contract_id: @contract.id, accepted_at: nil).order(:created_at)
    end

    def load_space_amendment
      all_rentals = @contract.space_rentals.includes(:location, :location_space).order(:starts_at)
      @rentals = all_rentals.select { |r| r.starts_at >= Time.current }
      @past_rental_count = all_rentals.size - @rentals.size
      @spaces_by_location = @rentals.filter_map(&:location).uniq.each_with_object({}) do |location, out|
        out[location.id] = location.location_spaces.by_name.to_a
      end
      @selected ||= {}
      @conflicts ||= []
    end

    # { rental_id => location_space_id or nil }. A space id that isn't one of
    # that venue's own rooms is dropped rather than quietly read as "entire
    # venue" — a bad id shouldn't silently empty the room.
    def submitted_space_selection
      raw = params[:spaces].is_a?(ActionController::Parameters) ? params[:spaces].to_unsafe_h : {}

      @rentals.each_with_object({}) do |rental, out|
        next unless raw.key?(rental.id.to_s)

        value = raw[rental.id.to_s].to_s
        if value.blank?
          out[rental.id] = nil
        elsif (@spaces_by_location[rental.location_id] || []).any? { |s| s.id == value.to_i }
          out[rental.id] = value.to_i
        end
      end
    end

    def space_name_for(location_id, location_space_id)
      return "Entire Venue" if location_space_id.blank?

      (@spaces_by_location[location_id] || []).find { |s| s.id == location_space_id }&.name || "Entire Venue"
    end
    helper_method :space_name_for

    # Plain English for what just moved where.
    def room_change_notice(moved)
      moved.group_by { |m| m[:space] }.map do |space, entries|
        "Moved #{entries.map { |e| e[:label] }.to_sentence} to #{space}"
      end.join(". ") + "."
    end

    def load_in_motion_contracts
      since = RECENTLY_SIGNED_WINDOW.ago
      actives = @active_contracts.includes(:contract_versions).to_a
      drafts = @draft_contracts.to_a
      # The calendar reads every active contract's shows and payments; batch
      # those lookups once for the lot, and let the calendar walk the same
      # loaded records.
      # preload_money_data also loads each payment's payout run, which
      # #late? and #payout_stage walk.
      Contract.preload_money_data(actives + drafts)
      @active_contracts = actives

      waiting_drafts, other_drafts = drafts.partition { |c| c.signing_mode_esign? && (c.signing_out_for_signature? || c.signing_awaiting_send?) }
      waiting_drafts.sort_by! { |c| c.signing_out_for_signature? ? 0 : 1 }
      other_drafts.sort_by! { |c| -c.created_at.to_i }

      # A payment past its due date isn't automatically something to chase: it
      # may already be staged in a payout run (nothing left to do but send the
      # run) or in a submitted one (the money is moving). Each contract lands in
      # the most urgent group it has a payment in, and carries only those
      # payments — the badge and the amount both speak about that money.
      groups = { overdue: [], in_draft: [], in_flight: [] }
      actives.each do |c|
        overdue = c.contract_payments.select { |p| p.status_pending? && p.overdue? }
        next if overdue.empty?

        by_stage = overdue.group_by { |p| p.payout_stage || :overdue }
        stage = groups.keys.find { |s| by_stage[s].present? }
        groups[stage] << [ c, by_stage[stage] ]
      end
      groups.each_value { |group| group.sort_by! { |_, payments| payments.map(&:due_date).min } }
      payment_contracts = groups.values.flatten(1).map(&:first)

      amending = (actives - payment_contracts).select(&:amendment_pending?)
      # The contractor asked about a date and nobody has answered (ContractDateRequests).
      # ...or requested to connect it to their own organization (ContractConnections).
      connecting_ids = ContractConnection.requested.where(contract_id: actives.map(&:id)).pluck(:contract_id).to_set
      asked_kinds = ContractDateRequest.where(contract_id: actives.map(&:id), status: "open").pluck(:contract_id, :kind)
                                       .group_by(&:first).transform_values { |rows| rows.map(&:last) }
      asking = (actives - payment_contracts - amending).select { |c| asked_kinds.key?(c.id) || connecting_ids.include?(c.id) }
      recent = (actives - payment_contracts - amending - asking).filter_map do |c|
        signed_at = [ c.executed_at, c.activated_at, c.contract_versions.filter_map(&:executed_at).max ].compact.max
        [ c, signed_at ] if signed_at && signed_at >= since
      end.sort_by { |_, at| -at.to_i }

      @in_motion_badges = {}
      # The money actually in question on the rows that are here because of a
      # payment — the list shows this instead of the whole contract's value.
      @in_motion_amounts = {}
      groups.each do |stage, group|
        phrase, color = PAYMENT_STAGE_LABELS.fetch(stage)
        group.each do |c, payments|
          noun = self.class.payment_stage_noun(payments)
          @in_motion_badges[c.id] = {
            text: payments.size == 1 ? "#{noun} #{phrase}" : "#{payments.size} #{noun} #{phrase}",
            color: color
          }
          # A TBD amount has no figure to show yet; if that's all there is, the
          # row falls back to the contract's own value.
          amount = payments.reject(&:amount_tbd?).sum { |p| p.amount.to_f }
          @in_motion_amounts[c.id] = { amount: amount, note: phrase, color: color } if amount.positive?
        end
      end
      amending.each do |c|
        @in_motion_badges[c.id] = c.signing_out_for_signature? ? { text: "Amendment out for signature", color: "amber" } : { text: "Amendment ready to send", color: "blue" }
      end
      asking.each do |c|
        text = if connecting_ids.include?(c.id) then "Connection requested"
        elsif asked_kinds[c.id].all? { |kind| kind == "question" } then "Question about a date"
        else "Date change requested"
        end
        @in_motion_badges[c.id] = { text: text, color: "amber" }
      end
      recent.each do |c, at|
        verb = c.signing_mode_esign? ? "Signed" : "Activated"
        @in_motion_badges[c.id] = { text: "#{verb} #{helpers.time_ago_in_words(at)} ago", color: "green" }
      end

      @in_motion_contracts = payment_contracts + waiting_drafts + asking + amending + other_drafts + recent.map(&:first)
    end

    # Needs a signature, so nothing goes live. The version carries the proposed
    # document — rendered by applying inside a rolled-back savepoint — plus the
    # amendment itself, which is applied for real when they sign.
    def stage_amendment_for_signature!(force_overlap)
      @contract.ensure_baseline_version!(created_by: Current.user)
      document, snapshot = @contract.preview_amendment(@amend_data, force_overlap: force_overlap)

      version = @contract.with_lock do
        @contract.contract_versions.create!(
          version_number: (@contract.contract_versions.maximum(:version_number) || 0) + 1,
          content_snapshot: document,
          deal_snapshot: snapshot,
          contract_template: @contract.contract_template,
          template_version: @contract.contract_template&.version,
          requires_signature: true,
          staged_amendment: @amend_data,
          force_overlap: force_overlap,
          change_summary: amendment_change_summary,
          created_by: Current.user
        )
      end

      # Back to unsent so the existing Prepare → Sign → Send wizard drives the
      # re-signature. amend_data stays put — it's what gets applied on signing.
      @contract.update!(signing_state: :unsent)
      # A contractor's request this amendment answers now waits on their own signature.
      ContractDateRequests.staged!(@contract, @amend_data, by: Current.user)
      redirect_to manage_sign_contract_wizard_path(@contract),
                  notice: "#{version.label} is ready. Sign it and send it to #{@contract.contractor_name} — " \
                          "nothing changes on the contract until they sign."
    end

    # An internal correction: no signature, so it takes effect at once.
    def apply_amendment_now!(force_overlap)
      @contract.ensure_baseline_version!(created_by: Current.user)
      # What changed, read before applying: afterwards the staged changes are
      # what the contract already has.
      summary = amendment_change_summary
      removing = @contract.space_rentals.where(id: Array(@amend_data["removed_rental_ids"])).to_a
      impact = ContractDateRemovalImpact.for_rentals(@contract, removing) if removing.any?
      @contract.transaction { @contract.apply_amendment!(@amend_data, force_overlap: force_overlap) }
      @contract.clear_amend_data
      remember_date_removal_follow_up!(impact) if impact

      version = @contract.cut_version!(requires_signature: false, created_by: Current.user, change_summary: summary)
      GenerateContractPdfJob.perform_later(@contract.id, version.id)
      redirect_to manage_contract_path(@contract),
                  notice: "Contract amended — recorded as #{version.label}."
    end


    # Remove a contract's own shows, and delete its production only when no other
    # contract still uses it and it has no remaining shows (productions are shared).
    def detach_and_maybe_delete_production(contract)
      candidate_productions = []

      # Remove the course RUNS this contract created — but only empty ones; never
      # delete a run people have paid for. The durable course production survives
      # if it still has other runs.
      contract.course_offerings.each do |offering|
        next if offering.course_registrations.confirmed.exists?
        candidate_productions << offering.production
        offering.destroy
      end
      candidate_productions << contract.production

      # Unlink any contract payments that reference these shows BEFORE destroying
      # them — contract_payments.show_id has a FK that blocks deleting a
      # referenced show. Payments can belong to other contracts, so we only drop
      # the show link, never the payment itself.
      show_ids = contract.contract_shows.pluck(:id)
      ContractPayment.where(show_id: show_ids).update_all(show_id: nil) if show_ids.any?
      # Suppress the per-show payment sync while destroying: a ShowFinancials
      # cascade fires it mid-destroy and it would re-link a payment to the very
      # show being deleted, violating the FK we just cleared.
      Show.without_contract_payment_sync { contract.contract_shows.destroy_all }

      # Delete any touched production that's now genuinely empty and unshared —
      # no other contracts, no remaining runs, no remaining shows.
      candidate_productions.compact.uniq.each do |production|
        next if production.contracts.where.not(id: contract.id).any?
        next if production.course_offerings.any?
        next if production.shows.reload.any?
        production.destroy
      end
    end

    # The bookings the amend steps should reflect: the rentals that survive
    # this amendment plus any newly-added ones. Shaped like draft bookings
    # ({ "starts_at" => iso, "duration" => hours }) for the shared partials.
    # [{ at:, kind:, line:, sub: }] for each date whose own terms this
    # amendment changes, in the words Review the dates uses.
    def amended_date_term_changes
      amend = @contract.amend_data
      return [] unless amend.key?("date_terms")

      bookings = effective_amend_bookings
      view = @contract.amend_terms_view(bookings)
      live = @contract.live_date_terms(bookings)
      staged = Hash(amend["date_terms"])
      bookings.filter_map do |booking|
        key = booking["starts_at"].to_s
        next if (staged[key] || {}) == (live[key] || {})

        type = booking["event_type"].presence || "show"
        line, sub = view.date_terms_words(type, staged[key] || {})
        { at: Time.zone.parse(key), kind: EventTypes.labels[type] || type.titleize, line: line, sub: sub, note: staged.dig(key, "note") }
      end.sort_by { |c| c[:at] }
    end

    # The deal config as this amendment has it so far: staged, else the
    # contract's own.
    def staged_amend_payment_config
      @contract.amend_data["payment_config"].presence || @contract.draft_payment_config
    end

    # The Tickets answer as this amendment has it so far. A contract that
    # has taken effect always has one (older ones through who_sells_tickets'
    # own fallback), so it reads as answered.
    def staged_tickets_answer
      config = staged_amend_payment_config
      who = config.key?("who_sells_tickets") ? config["who_sells_tickets"].presence : @contract.who_sells_tickets
      ContractTicketsAnswer.read(who: who, answered: true, ticketing: @contract.amend_data["ticketing"] || @contract.draft_ticketing,
                                 contractor_url: config["contractor_tickets_url"], organization: Current.organization)
    end

    def same_tickets?(a, b)
      a.answer == b.answer && a.url == b.url && a.tiers == b.tiers && a.discounts == b.discounts &&
        a.ticketing["cocoscout"] == b.ticketing["cocoscout"]
    end

    # Everything the amend flow's Tickets screen shows; answer is what was
    # just sent when the step is shown again with a problem.
    def load_amend_tickets(answer = nil)
      @tickets = answer || staged_tickets_answer
      @offered = ContractTicketsAnswer.offered(Current.organization)
      staged = @contract.amend_data
      @shares_ticket_sales = if params.key?(:shares_ticket_sales) then params[:shares_ticket_sales] != "0"
      elsif staged.key?("shares_ticket_sales") then staged["shares_ticket_sales"]
      else @contract.shares_ticket_sales
      end
      @tiers_required = Current.organization.contracts_require_tickets?
      @contract_comps_words = ContractTicketsAnswer.contract_comps_words(Current.organization)
    end

    def effective_amend_bookings
      amend = @contract.amend_data
      removed = amend["removed_rental_ids"] || []
      remaining = @contract.space_rentals.where.not(id: removed).includes(:shows).order(:starts_at)
      remaining.map do |r|
        { "starts_at" => r.starts_at.iso8601, "duration" => ((r.ends_at - r.starts_at) / 1.hour).round(1),
          "event_type" => r.shows.first&.event_type || "show", "location_id" => r.location_id, "space_id" => r.location_space_id,
          "event_starts_at" => r.event_starts_at&.iso8601, "event_ends_at" => r.event_ends_at&.iso8601 }
      end +
        (amend["new_bookings"] || []).map do |b|
          { "starts_at" => b["starts_at"], "duration" => b["duration"], "event_type" => b["event_type"].presence || "show",
            "location_id" => b["location_id"], "space_id" => b["space_id"],
            "event_starts_at" => b["event_starts_at"].presence, "event_ends_at" => b["event_ends_at"].presence }
        end
    end

    # The real scheduling conflicts this amendment's new events would create: a
    # new booking in a specific room that overlaps (in time) an existing booking
    # in that same room, or another new booking in the batch. Entire-venue
    # bookings are never checked (matching SpaceRental's own rule), and rentals
    # being removed in this same amendment don't count. Returns a list shaped for
    # the review's conflict modal.
    def detect_amend_conflicts(new_bookings, removed_rental_ids)
      buffer = 1.minute

      pending = new_bookings.filter_map do |b|
        next if b["space_id"].blank?

        starts = (Time.zone.parse(b["starts_at"]) rescue nil)
        next unless starts

        ends = starts + (b["duration"] || 2).to_f.hours
        { space_id: b["space_id"].to_i, starts: starts, ends: ends }
      end

      pending.map do |nb|
        against = []

        SpaceRental.joins(:contract)
                   .where(location_space_id: nb[:space_id])
                   .where.not(id: removed_rental_ids)
                   .where.not(contracts: { status: "cancelled" })
                   .where("space_rentals.starts_at < ? AND space_rentals.ends_at > ?", nb[:ends] - buffer, nb[:starts] + buffer)
                   .includes(:contract).each do |rental|
          who = rental.contract_id == @contract.id ? "This contract" : (rental.contract.contractor_name.presence || "Another contract")
          against << { label: who, when: conflict_window(rental.starts_at, rental.ends_at) }
        end

        pending.each do |other|
          next if other.equal?(nb) || other[:space_id] != nb[:space_id]
          next unless other[:starts] < nb[:ends] - buffer && other[:ends] > nb[:starts] + buffer

          against << { label: "Another new event", when: conflict_window(other[:starts], other[:ends]) }
        end

        next if against.empty?

        space = @spaces_map[nb[:space_id]]
        {
          space_name: space&.name || "Room",
          location_name: space&.location&.name,
          when: conflict_window(nb[:starts], nb[:ends]),
          against: against
        }
      end.compact
    end

    def conflict_window(starts, ends)
      "#{starts.strftime('%b %-d, %-l:%M %p').strip} – #{ends.strftime('%-l:%M %p').strip}"
    end

    # Basis a structure/config settles on — mirrors the create wizard.
    def settlement_basis_for(structure, config)
      case structure
      when "revenue_share" then "revenue_share"
      when "flat_fee"
        config["flat_fee_direction"] == "ticket_revenue_minus_fee" ? "revenue_minus_fee" : "flat"
      else "flat"
      end
    end

    # The derived money direction for a staged deal, without mutating the live
    # contract — mirrors Contract#settlement_direction.
    def derived_settlement_direction(structure, config)
      case settlement_basis_for(structure, config)
      when "revenue_share"
        config["who_sells_tickets"] == "org" ? "outgoing" : "incoming"
      when "revenue_minus_fee"
        "outgoing"
      else
        # A per-event fee has its own answer, not the flat fee's.
        return config["per_event_direction"] == "outgoing" ? "outgoing" : "incoming" if structure == "per_event"

        dir = config["flat_fee_direction"]
        %w[incoming outgoing].include?(dir) ? dir : "incoming"
      end
    end

    # Booking generation helpers (borrowed from wizard)
    def generate_bookings_from_rules(rules)
      return [] if rules.blank?

      rules_array = if rules["rules"].is_a?(Array)
        rules["rules"]
      elsif rules["mode"].present?
        [ rules ]
      else
        []
      end

      all_bookings = []
      rules_array.each do |rule|
        all_bookings.concat(generate_bookings_from_single_rule(rule))
      end

      all_bookings.sort_by { |b| b["starts_at"].to_s }
    end

    def generate_bookings_from_single_rule(rule)
      return [] if rule.blank?

      bookings = []
      mode = rule["mode"]

      if mode == "single"
        return [] if rule["starts_at"].blank?

        # Parse through Time.zone to ensure correct timezone (datetime-local inputs
        # have no timezone info, so we must interpret them in the app's timezone)
        parsed_starts_at = Time.zone.parse(rule["starts_at"])

        booking = {
          "location_id" => rule["location_id"],
          "space_id" => rule["space_id"],
          "starts_at" => parsed_starts_at.iso8601,
          "duration" => rule["duration"] || "2",
          "notes" => rule["notes"],
          # Per-booking, so one amendment can add a rehearsal and a show.
          "event_type" => rule["event_type"].presence
        }

        # Include event_starts_at if different from rental start
        if rule["event_starts_at"].present?
          parsed_event_starts_at = Time.zone.parse(rule["event_starts_at"])
          booking["event_starts_at"] = parsed_event_starts_at.iso8601
        end

        # Include event_ends_at if different from rental end
        if rule["event_ends_at"].present?
          parsed_event_ends_at = Time.zone.parse(rule["event_ends_at"])
          booking["event_ends_at"] = parsed_event_ends_at.iso8601
        end

        bookings << booking
      elsif mode == "recurring"
        location_id = rule["location_id"]
        space_id = rule["space_id"]
        frequency = rule["frequency"] || "weekly"
        day_of_week = (rule["day_of_week"] || "5").to_i
        time = rule["time"] || "19:00"
        duration = rule["duration"] || "2"
        start_date = Date.parse(rule["start_date"]) rescue Date.current
        end_date = Date.parse(rule["end_date"]) rescue (start_date + 3.months)
        notes = rule["notes"]

        week_ordinal = (rule["week_ordinal"] || "1").to_i
        monthly_day_of_week = (rule["monthly_day_of_week"] || day_of_week).to_i

        current_date = start_date

        case frequency
        when "daily"
          # Start on start_date
        when "monthly_day"
          current_date = find_nth_weekday_of_month(start_date.year, start_date.month, monthly_day_of_week, week_ordinal)
          if current_date < start_date
            next_month = start_date.next_month
            current_date = find_nth_weekday_of_month(next_month.year, next_month.month, monthly_day_of_week, week_ordinal)
          end
        when "monthly_date"
          # Use start_date's day of month
        else
          until current_date.wday == day_of_week
            current_date += 1.day
          end
        end

        max_events = 52
        count = 0
        event_time = rule["event_time"] # Optional different time for actual event start
        event_end_time = rule["event_end_time"] # Optional different time for actual event end
        event_type = rule["event_type"].presence

        while current_date <= end_date && count < max_events
          # Use Time.zone.parse to respect Rails time zone settings
          starts_at = Time.zone.parse("#{current_date} #{time}")

          booking = {
            "location_id" => location_id,
            "space_id" => space_id,
            "starts_at" => starts_at.iso8601,
            "duration" => duration,
            "notes" => notes,
            "event_type" => event_type
          }

          # Add event_starts_at if event_time is specified
          if event_time.present?
            event_starts_at = Time.zone.parse("#{current_date} #{event_time}")
            booking["event_starts_at"] = event_starts_at.iso8601
          end

          # Add event_ends_at if event_end_time is specified
          if event_end_time.present?
            event_ends_at = Time.zone.parse("#{current_date} #{event_end_time}")
            booking["event_ends_at"] = event_ends_at.iso8601
          end

          bookings << booking

          count += 1

          case frequency
          when "daily"
            current_date += 1.day
          when "weekly"
            current_date += 1.week
          when "biweekly"
            current_date += 2.weeks
          when "monthly_day"
            next_month = current_date.next_month
            current_date = find_nth_weekday_of_month(next_month.year, next_month.month, monthly_day_of_week, week_ordinal)
          when "monthly_date"
            current_date = current_date.next_month
          end
        end
      end

      bookings
    end

    def find_nth_weekday_of_month(year, month, wday, ordinal)
      first_of_month = Date.new(year, month, 1)

      if ordinal == 5
        last_of_month = first_of_month.end_of_month
        target = last_of_month
        until target.wday == wday
          target -= 1.day
        end
        target
      else
        target = first_of_month
        until target.wday == wday
          target += 1.day
        end
        target += (ordinal - 1).weeks
        target
      end
    end

    # { rental_id => its four times } from the bookings step's "Change time"
    # fields: only this contract's nights, only real changes, never one being
    # removed.
    def submitted_moves(removed_rental_ids)
      raw = params[:moved].is_a?(ActionController::Parameters) ? params[:moved].to_unsafe_h : {}
      removed = removed_rental_ids.map(&:to_i)
      rentals = @contract.space_rentals.where(id: raw.keys).index_by { |r| r.id.to_s }

      raw.each_with_object({}) do |(id, fields), out|
        rental = rentals[id.to_s]
        next unless rental && fields.is_a?(Hash) && !removed.include?(rental.id)

        times = ContractDateChanges.times_from(rental, fields)
        out[rental.id.to_s] = times.transform_keys(&:to_s).transform_values { |at| at&.iso8601 } if times
      end
    end

    # The staged moves, read back against the nights as they are now.
    def staged_moves(amend_data, rentals)
      removed = (amend_data["removed_rental_ids"] || []).map(&:to_i)
      by_id = rentals.index_by(&:id)

      (amend_data["moved_rentals"] || {}).filter_map do |id, value|
        rental = by_id[id.to_i]
        next unless rental && !removed.include?(rental.id)

        times = ContractDateChanges.staged_times(rental, value)
        next unless times

        { rental: rental, times: times, new_starts_at: times[:starts_at], new_ends_at: times[:ends_at] }
      end.sort_by { |move| move[:rental].starts_at }
    end

    def build_unified_event_list(remaining_rentals, new_bookings, locations_map, spaces_map, moves = [])
      events = []
      moves_by_rental = moves.index_by { |move| move[:rental].id }

      # Add existing (kept) rentals. If the show runs at a different time within
      # the booked slot, surface that alternate window for display. A night
      # changing time shows where it's going, and where it was.
      remaining_rentals.each do |rental|
        times = moves_by_rental[rental.id]&.dig(:times) ||
                { starts_at: rental.starts_at, ends_at: rental.ends_at, event_starts_at: rental.event_starts_at, event_ends_at: rental.event_ends_at }
        show_start = times[:event_starts_at] || times[:starts_at]
        show_end = times[:event_ends_at] || times[:ends_at]
        separate = show_start != times[:starts_at] || show_end != times[:ends_at]
        events << {
          type: :existing,
          starts_at: times[:starts_at],
          ends_at: times[:ends_at],
          moved_from: (rental if moves_by_rental[rental.id]),
          location_name: rental.location&.name,
          space_name: rental.location_space&.name,
          duration: ((times[:ends_at] - times[:starts_at]) / 1.hour).round(1),
          event_starts_at: (show_start if separate),
          event_ends_at: (show_end if separate),
          event_types: rental.shows.map(&:event_type).compact.uniq
        }
      end

      # A new night with no type picked becomes the contract's own type when
      # applied (create_amended_booking!), so it says that here.
      default_event_type = @contract.default_event_type

      # Add new bookings, carrying the alternate show time set on the bookings step.
      new_bookings.each do |booking|
        starts_at = Time.zone.parse(booking["starts_at"])
        location = locations_map[booking["location_id"].to_i]
        space = spaces_map[booking["space_id"].to_i]
        duration = booking["duration"].to_f
        event_starts_at = (Time.zone.parse(booking["event_starts_at"]) if booking["event_starts_at"].present?)
        event_ends_at = (Time.zone.parse(booking["event_ends_at"]) if booking["event_ends_at"].present?)

        events << {
          type: :new,
          starts_at: starts_at,
          ends_at: starts_at + duration.hours,
          location_name: location&.name,
          space_name: space&.name,
          duration: duration,
          event_types: [ booking["event_type"].presence || default_event_type ],
          event_starts_at: event_starts_at,
          event_ends_at: event_ends_at
        }
      end

      # Sort by date
      events.sort_by { |e| e[:starts_at] }
    end

    def set_contract
      @contract = Current.organization.contracts.find(params[:id])
    end

    def contract_params
      params.require(:contract).permit(
        :contractor_name, :contractor_email, :contractor_phone, :contractor_address,
        :contract_start_date, :contract_end_date, :notes, :terms
      )
    end
  end
end
