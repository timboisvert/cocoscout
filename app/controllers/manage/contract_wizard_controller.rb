# frozen_string_literal: true

module Manage
  class ContractWizardController < ManageController
    include CrossOrgPersonLookup
    before_action :set_contract, except: %i[new create_draft]
    # A contract that's live is only in the wizard to have an amendment
    # signed and sent: Prepare, Sign, and Send. Its other steps hold what was
    # entered when the contract was first written, not the contract as it
    # stands or the amendment (Tim, 2026-11-30: Review listed two old dates).
    before_action :keep_live_contract_to_signing, except: %i[new create_draft resume prepare save_prepare sign save_sign
                                                             send_step save_send link_signer unsign cancel]

    # Step 1: Choose the contractor. A GET must never mint a draft — Turbo
    # prefetches links on hover, so a create-on-GET here stamped out an identical
    # step-2 draft per hover. With ?contractor_id= we reuse that contractor's
    # untouched draft if one exists, else show the picker preselected; the
    # contractor page's "New Contract" buttons POST straight to create_draft.
    def new
      if params[:contractor_id].present?
        contractor = Current.organization.contractors.find_by(id: params[:contractor_id])
        if contractor
          if (draft = reusable_bare_draft_for(contractor))
            redirect_to manage_production_contract_wizard_path(draft)
            return
          end
          @preselected_contractor_id = contractor.id
        end
      end

      @contract = Current.organization.contracts.build
      @contractors = Current.organization.contractors.alphabetical
    end

    def create_draft
      contractor_id = params.dig(:contract, :contractor_id).presence || params[:contractor_id].presence
      contractor = Current.organization.contractors.find_by(id: contractor_id)

      # Require a contractor to be selected
      unless contractor
        @contract = Current.organization.contracts.build
        @contractors = Current.organization.contractors.alphabetical
        flash.now[:alert] = "Please select a contractor or create a new one."
        render :new, status: :unprocessable_content
        return
      end

      @contract = build_draft_for(contractor)

      if @contract.persisted?
        redirect_to manage_production_contract_wizard_path(@contract)
      else
        @contractors = Current.organization.contractors.alphabetical
        render :new, status: :unprocessable_content
      end
    end

    # Step "About" (a): what this contract is FOR — its name, and whether it's a
    # brand-new production or an existing one. (Moved off the create screen so
    # picking a contractor is the only thing step 1 asks.)
    def production
      @step = 1
      @linkable_productions = linkable_productions
      @link_production_id = @contract.draft_data["link_production_id"]
    end

    def save_production
      # The choice made is the one that counts (Tim, 2026-11-20: "A new
      # production" named Kid-Prov became Kawaii Comedy). The existing
      # production's dropdown is only hidden when "A new production" is
      # chosen, so a value left in it is still sent, and it used to win. It
      # is read only when "An existing production" is the choice; a form
      # with no choice (no existing productions to pick) is a new one.
      existing = params[:production_mode] == "existing"
      linked = existing ? linkable_productions.find_by(id: params[:link_production_id].presence) : nil
      @contract.production_name = linked&.name.presence || params[:production_name].presence

      if linked
        @contract.draft_data = @contract.draft_data.merge("link_production_id" => linked.id)
      else
        # Switched back to "new production" — drop any prior link.
        @contract.draft_data = @contract.draft_data.except("link_production_id")
      end
      @contract.save!

      redirect_to manage_signing_contract_wizard_path(@contract)
    end

    # Step "About" (b): how this contract gets signed — CocoScout e-signature, or
    # the classic "already signed / I'll upload it" offline path. Stored on the
    # contract so the rest of the flow (and rollout of in-flight contracts) can key
    # off it; defaults to :offline so nothing changes unless e-sign is chosen.
    def signing
      @step = 1
    end

    def save_signing
      mode = params[:signing_mode] == "esign" ? "esign" : "offline"
      @contract.signing_mode = mode
      @contract.draft_data = @contract.draft_data.merge("signing_chosen" => true)
      @contract.save!
      redirect_to manage_people_contract_wizard_path(@contract)
    end

    # Step "Who's on this contract" (Tim, 2026-10-16 as the Team step;
    # 2026-10-17 contract people, docs/contract_people_plan.md): the people
    # the contractor brings, put on the contract the moment it's activated
    # (Contract#apply_draft_people!, ContractPeopleAdder) as contract people,
    # never production team members. Staged in draft_data["people"] as
    # user_id or email and a display name; never an outsider's email. The
    # contract's signer is suggested first.
    PEOPLE_STEP = 12

    def people
      @step = PEOPLE_STEP
      stage_suggested_person! unless @contract.draft_data.key?("people") || @contract.draft_data.key?("team")
      @people = @contract.draft_people
      user_ids = @people.filter_map { |member| member["user_id"] }
      @people_users = User.where(id: user_ids).includes(:default_person, :organization_roles).index_by(&:id)
    end

    def save_people
      redirect_to manage_bookings_contract_wizard_path(@contract)
    end

    def add_person
      entry = if params[:person_id].present?
        # Anyone on CocoScout with an account, found by search; only their
        # user id and name are kept.
        person = find_person_for_attach(params[:person_id])
        if person&.user_id
          { "user_id" => person.user_id, "name" => person.name }
        elsif person && person.email.present?
          # A profile with no account: invited to make one when the contract is activated.
          { "person_id" => person.id, "email" => person.email.strip.downcase, "name" => person.name }
        end
      elsif params[:email].present?
        email = params[:email].to_s.strip.downcase
        if (user = User.find_by(email_address: email))
          { "user_id" => user.id, "name" => user.person&.name.presence || params[:name].to_s.squish.presence || "Someone new" }
        elsif email.match?(URI::MailTo::EMAIL_REGEXP)
          { "email" => email, "name" => params[:name].to_s.squish.presence }
        end
      end
      return redirect_to(manage_people_contract_wizard_path(@contract), alert: "Pick someone, or enter their name and email.") unless entry

      stage_people!(@contract.draft_people.reject { |member| same_person?(member, entry) } + [ entry ])
      redirect_to manage_people_contract_wizard_path(@contract), notice: "#{entry['name'] || entry['email']} is on the contract."
    end

    def remove_person
      gone = { "user_id" => params[:user_id].presence&.to_i, "email" => params[:email].presence }
      stage_people!(@contract.draft_people.reject { |member| same_person?(member, gone) })
      redirect_to manage_people_contract_wizard_path(@contract)
    end

    # Resume a draft contract at its last step. The two "About" micro-steps come
    # before any wizard_step is banked, so send a still-nameless draft back there.
    def resume
      # Once it's been sent (or signed), the wizard is done — the contract page is
      # where you track and manage it.
      if @contract.signing_out_for_signature? || @contract.signing_executed?
        redirect_to manage_contract_path(@contract)
        return
      end

      if @contract.production_name.blank?
        redirect_to manage_production_contract_wizard_path(@contract)
        return
      end

      step = @contract.wizard_step || 2
      step = 2 if step < 2
      redirect_to wizard_step_path(step)
    end

    # Step 1: Contractor info (deprecated - redirect to bookings)
    def contractor
      # Contractor is now selected at contract creation, skip to bookings
      redirect_to manage_bookings_contract_wizard_path(@contract)
    end

    def save_contractor
      # Redirect to bookings since this step is deprecated
      redirect_to manage_bookings_contract_wizard_path(@contract)
    end

    # Step 2: Bookings (space/time reservations)
    def bookings
      @step = 2
      @locations = Current.organization.locations.pickable(Location.ids_named_in(@contract.draft_data)).includes(:location_spaces)
      @existing_rules = @contract.draft_booking_rules || {}
    end

    def save_bookings
      # Parse the booking rules from the form - now supports multiple rules
      booking_mode = params[:booking_mode] || "single"

      if params[:booking_rules_json].present?
        # New multi-rule format
        rules_array = JSON.parse(params[:booking_rules_json]) rescue []
        rules = { "rules" => rules_array, "booking_mode" => booking_mode }
      else
        # Legacy single-rule format for backward compatibility
        mode = params[:booking_mode]

        single_rule = if mode == "recurring"
          {
            "mode" => "recurring",
            "location_id" => params[:recurring_location],
            "space_id" => params[:recurring_space],
            "frequency" => params[:recurring_frequency],
            "day_of_week" => params[:recurring_day_of_week],
            "time" => params[:recurring_time],
            "duration" => params[:recurring_duration],
            "start_date" => params[:recurring_start_date],
            "event_count" => params[:recurring_event_count],
            "notes" => params[:recurring_notes]
          }
        else
          {
            "mode" => "single",
            "location_id" => params[:single_location],
            "space_id" => params[:single_space],
            "starts_at" => params[:single_starts_at],
            "duration" => params[:single_duration],
            "notes" => params[:single_notes]
          }
        end
        rules = { "rules" => [ single_rule ], "booking_mode" => booking_mode }
      end

      @contract.update_draft_step(:booking_rules, rules)
      # The dates themselves, straight from the rules: Financials' Review the
      # dates shows them (the old "Review your schedule" step is gone).
      bookings = generate_bookings_from_rules(rules)
      # What was entered is kept, so the step comes back filled in.
      if (problem = @contract.show_outside_hold_words(bookings))
        return redirect_to(manage_bookings_contract_wizard_path(@contract), alert: problem)
      end
      @contract.update_draft_step(:bookings, bookings)
      @contract.update_column(:wizard_step, [ TICKETS_STEP, @contract.wizard_step ].max)
      redirect_to manage_tickets_contract_wizard_path(@contract)
    end

    # The old "Review your schedule" step: the dates now show on Financials'
    # Review the dates, so an old link lands on the deal.
    def schedule_preview
      redirect_to manage_payments_contract_wizard_path(@contract)
    end

    # Step 3: Tickets (Tim, 2026-11-29). One question, "Where do people get
    # tickets for these nights?", before the money: on CocoScout (tiers,
    # codes, when sales open, who sees them), sold somewhere else by us, sold
    # by the contractor, or no tickets. Its answer decides which deals
    # Financials offers. Every contract passes through it (3 was the old
    # "Review your schedule" step's number, long gone).
    TICKETS_STEP = 3

    def tickets
      @step = TICKETS_STEP
      load_tickets_step
    end

    def save_tickets
      answer = ContractTicketsAnswer.from_params(
        answer: params[:tickets_answer], ticketing_json: params[:ticketing], open_sales: params[:open_sales],
        url: params[:tickets_answer] == "contractor" ? params[:contractor_url] : params[:elsewhere_url],
        way: params.permit(:tickets_pricing, :pwyc_minimum_on, :pwyc_minimum, :pwyc_quantity).to_h.symbolize_keys
      )
      if (problem = answer.problem(Current.organization))
        @step = TICKETS_STEP
        load_tickets_step(answer)
        @tickets_problem = problem
        flash.now[:alert] = problem
        render :tickets, status: :unprocessable_content
        return
      end

      # A different seller turns a split's payments the other way, so a deal
      # saved before the change has to be saved again before it's used.
      seller_changed = @contract.tickets_answered? && @contract.tickets_seller != answer.who_sells
      config = answer.merge_into(@contract.draft_payment_config)
      config["deal_needs_review"] = true if seller_changed && @contract.draft_data.key?("payment_structure")
      @contract.draft_data = @contract.draft_data.merge("payment_config" => config, "ticketing" => answer.ticketing)
      # The people on the contract always see how tickets are selling (Tim,
      # 2026-12-06): nothing on this step switches it off.
      @contract.shares_ticket_sales = true
      # Whether its checkout offers the contractor's mailing list (on to start).
      @contract.offers_mailing_list = params[:offers_mailing_list] != "0" if answer.cocoscout?
      @contract.save!
      @contract.update_column(:wizard_step, [ 4, @contract.wizard_step ].max)
      redirect_to manage_payments_contract_wizard_path(@contract)
    end

    # The old Ticketing step, which came after Financials and only when we
    # sold the tickets: an old link lands on Tickets.
    def ticketing
      redirect_to manage_tickets_contract_wizard_path(@contract)
    end

    def save_ticketing
      redirect_to manage_tickets_contract_wizard_path(@contract)
    end

    # Step 6: Services (optional) — draw from the org catalog, override price/qty.
    # Per-event services need the booked dates to hang themselves on.
    def tech
      @step = 6
      @service_options = Current.organization.house_services.offered_on_contracts.ordered.includes(:house_roles)
      @existing_services = @contract.draft_services
      @bookings = @contract.draft_bookings || []
    end

    def save_tech
      # Collect the chosen service line items (incl. per-event date/hours
      # selections) into draft_data["services"]. One shared parser with the
      # amend path so the two can't drift.
      services = Contract.normalize_service_rows(params[:services])

      @contract.update_draft_step(:services, services)

      # E-sign contracts generate their signed PDF — they never upload one, so
      # skip the Documents step and go straight to Review & Send.
      if @contract.signing_mode_esign?
        @contract.update_column(:wizard_step, [ 8, @contract.wizard_step ].max)
        redirect_to manage_review_contract_wizard_path(@contract)
      else
        @contract.update_column(:wizard_step, [ 7, @contract.wizard_step ].max)
        redirect_to manage_documents_contract_wizard_path(@contract)
      end
    end

    # Step 4: Financials — how the deal settles. Who sells the tickets is the
    # Tickets step's answer, carried here as one line.
    def payments
      # The deals on offer depend on the Tickets answer, so it comes first.
      return redirect_to(manage_tickets_contract_wizard_path(@contract)) unless tickets_step_done?

      @step = 4
      @tickets_answer = @contract.tickets_answer
      @deal_problem = @contract.deal_tickets_problem
      @existing_payments = @contract.draft_payments
      @existing_payment_structure = @contract.draft_payment_structure
      @existing_payment_config = @contract.draft_payment_config
      @offline_payment_methods = @contract.offline_payment_methods
      @bookings = @contract.draft_bookings || []
      @bookings_count = @bookings.count
    end

    def save_payments
      payments_data = params[:payments].present? ? JSON.parse(params[:payments]) : []
      payment_structure = params[:payment_structure].presence || "flat_fee"
      payment_config = params[:payment_config].present? ? JSON.parse(params[:payment_config]) : {}

      return redirect_to(manage_tickets_contract_wizard_path(@contract)) unless tickets_step_done?

      # Who sells the tickets, and their link, are the Tickets step's: kept
      # as that step stored them, whatever this form sent.
      stored = @contract.draft_payment_config
      payment_config.delete("deal_needs_review") # saving the deal is what settles it
      payment_config["who_sells_tickets"] = stored["who_sells_tickets"]
      payment_config["contractor_tickets_url"] = stored["contractor_tickets_url"]
      # A split needs tickets, and tickets minus our fee needs us selling them.
      if (problem = @contract.deal_tickets_problem(config: payment_config, structure: payment_structure))
        return redirect_to(manage_payments_contract_wizard_path(@contract), alert: problem)
      end

      payment_config["settlement_basis"] = settlement_basis_for(payment_structure, payment_config)

      # How they may pay us. Online is always allowed; the offline methods are
      # whatever this deal ticks, starting from the org's default.
      offline = Array(params[:offline_payment_methods]) & Contract::OFFLINE_PAYMENT_METHODS
      payment_config["accepted_payment_methods"] = [ "online" ] + offline
      # Non-ticketed events with their own rate (a rehearsal fee).
      payment_config["event_rates"] = Contract.normalize_event_rates(params[:event_rates] || {})
      # Paid in a few payments: a date each, percents adding up to all of it.
      payment_config["per_event_installments"] = Contract.normalize_plan_parts(payment_config["per_event_installments"])
      # Dates with terms of their own (Review the dates) keep them.
      payment_config["date_terms"] = @contract.draft_date_terms if @contract.draft_date_terms.any?

      @contract.update_draft_step(:payment_structure, payment_structure)
      @contract.update_draft_step(:payment_config, payment_config)

      # Stamp every deal-generated payment with the derived direction, so
      # client-side generation can never produce the wrong direction for the four
      # cases. By-hand extras keep the direction chosen in the add-payment modal.
      direction = @contract.settlement_direction
      payments_data = payments_data.map { |p| p["extra"] ? p : p.merge("direction" => direction) }
      # The deal's own list; each date's own fee is applied when it's billed.
      @contract.update_draft_step(:payments, payments_data)

      # Auto-set contract dates from bookings
      if @contract.contract_start_date.blank? || @contract.contract_end_date.blank?
        booking_dates = @contract.draft_bookings.map { |b| Time.zone.parse(b["starts_at"])&.to_date }.compact
        if booking_dates.any?
          @contract.contract_start_date = booking_dates.min if @contract.contract_start_date.blank?
          @contract.contract_end_date = booking_dates.max if @contract.contract_end_date.blank?
          @contract.save!
        end
      end

      # Then every date, and what the deal means for it (Review the dates).
      redirect_to manage_review_dates_contract_wizard_path(@contract)
    end

    # Financials, second screen (2026-10-16): every booked date with its terms,
    # each editable for that date alone, down to $0. Replaces the old "Review
    # your schedule" step.
    def review_dates
      @step = 4
      @bookings = (@contract.draft_bookings || []).sort_by { |b| b["starts_at"].to_s }
      @locations = Current.organization.locations.includes(:location_spaces)
      @locations_map = @locations.index_by(&:id)
      @spaces_map = @locations.flat_map(&:location_spaces).index_by(&:id)
    end

    # Edit one date's terms, or several ticked together: dates[] are booking
    # starts_at values, values[event_type] the new figure for each kind of date
    # among them (blank is the deal's), note beside them all.
    def save_review_dates
      dates = Array(params[:dates]).compact_blank
      types = @contract.draft_bookings.to_h { |b| [ b["starts_at"].to_s, b["event_type"].presence || "show" ] }
      saved = 0
      params.fetch(:values, {}).each do |type, value|
        field = @contract.date_term_field(type)
        picked = dates.select { |d| types[d] == type }
        next unless field && picked.any?

        @contract.set_draft_date_terms!(picked, value: value, note: params[:note], field: field, whole: params.dig(:units, type) == "date")
        saved += picked.size
      end
      redirect_to manage_review_dates_contract_wizard_path(@contract),
                  notice: saved.zero? ? "Nothing to change on those dates." : "#{helpers.pluralize(saved, 'date')} saved."
    end

    def finish_review_dates
      @contract.update_column(:wizard_step, [ 6, @contract.wizard_step ].max)
      redirect_to manage_tech_contract_wizard_path(@contract)
    end

    # Step 7: Document upload (offline contracts only — e-sign generates its PDF).
    def documents
      return redirect_to manage_review_contract_wizard_path(@contract) if @contract.signing_mode_esign?

      @step = 7
      @documents = @contract.contract_documents.recent
    end

    def save_documents
      if params[:contract_document].present? && params[:contract_document][:file].present?
        doc = @contract.contract_documents.build(
          name: params[:contract_document][:name].presence || "Contract Document",
          document_type: "signed_contract"
        )
        doc.file.attach(params[:contract_document][:file])

        unless doc.save
          @step = 7
          @documents = @contract.contract_documents.recent
          flash.now[:alert] = doc.errors.full_messages.join(", ")
          render :documents, status: :unprocessable_content
          return
        end
      end

      @contract.update_column(:wizard_step, [ 8, @contract.wizard_step ].max)
      redirect_to manage_review_contract_wizard_path(@contract)
    end

    def delete_document
      doc = @contract.contract_documents.find(params[:document_id])
      doc.destroy
      redirect_to manage_documents_contract_wizard_path(@contract), notice: "Document deleted."
    end

    # Step 8: Review the DATA. Offline contracts activate here; e-sign contracts
    # confirm the data is right, then continue into Prepare → Sign → Send.
    def review
      @step = 8
      check_activation
      @conflicts = contract_conflicts
    end

    # E-sign proceed from Review → Prepare. We re-check for booking conflicts at
    # submit time (the page may have sat open while the calendar changed). If a
    # conflict now exists and the producer hasn't chosen to schedule anyway, we
    # bounce back to Review with the conflict bar. Otherwise we persist their
    # override decision (the rentals aren't created until signing) and continue.
    def save_review
      return redirect_to manage_review_contract_wizard_path(@contract) unless @contract.signing_mode_esign?

      @conflicts = contract_conflicts
      override = params[:allow_overlap] == "1"

      if @conflicts.any? && !override
        @step = 8
        check_activation
        flash.now[:alert] = "There's a scheduling conflict — choose how to handle it before continuing."
        render :review, status: :unprocessable_content
        return
      end

      # The Tickets step answered, and a deal that fits its answer.
      if tickets_problems.any?
        @step = 8
        check_activation
        render :review, status: :unprocessable_content
        return
      end

      persist_overlap_override(override)
      redirect_to manage_prepare_contract_wizard_path(@contract)
    end

    # Step 9: Prepare — pick the template and preview the fully rendered contract,
    # then lock it in. (?template_id= re-previews a different template.)
    def prepare
      return redirect_to manage_review_contract_wizard_path(@contract) unless @contract.signing_mode_esign?

      @step = 9
      @contract.update_column(:wizard_step, [ 9, @contract.wizard_step ].max)
      @active_templates = @contract.organization.contract_templates.active.order(:name)
      @selected_template = @active_templates.find { |t| t.id == params[:template_id].to_i } ||
                           @contract.contract_template || @active_templates.first
      @rendered_document = @selected_template ? @contract.document_to_sign(template: @selected_template) : nil
    end

    def save_prepare
      template = @contract.organization.contract_templates.active.find_by(id: params[:contract_template_id])
      unless template
        redirect_to manage_prepare_contract_wizard_path(@contract), alert: "Choose a contract template."
        return
      end

      @contract.prepare_for_signature!(template: template)
      @contract.update_column(:wizard_step, [ 10, @contract.wizard_step ].max)
      redirect_to manage_sign_contract_wizard_path(@contract)
    end

    # Step 10: Sign — the org's own deliberate signature over the locked document.
    def sign
      return redirect_to manage_review_contract_wizard_path(@contract) unless @contract.signing_mode_esign?
      return redirect_to manage_prepare_contract_wizard_path(@contract) if @contract.contract_template.nil?

      @step = 10
      @contract.update_column(:wizard_step, [ 10, @contract.wizard_step ].max)
      @rendered_document = @contract.document_to_sign
    end

    def save_sign
      signer_name = params[:signer_name].to_s.strip

      if signer_name.blank? || params[:agree] != "1"
        @step = 10
        @rendered_document = @contract.document_to_sign
        flash.now[:alert] = "Type your name and confirm to sign."
        render :sign, status: :unprocessable_content
        return
      end

      @contract.sign_by_org!(signer_name: signer_name, signed_by: Current.user, request: request)
      @contract.update_column(:wizard_step, [ 11, @contract.wizard_step ].max)
      redirect_to manage_send_contract_wizard_path(@contract)
    end

    # Step 11: Send — review what's going out, then send it for signature.
    def send_step
      return redirect_to manage_review_contract_wizard_path(@contract) unless @contract.signing_mode_esign?
      # Signed and not yet sent. Contract#organization_signature won't do: on
      # an amendment nobody has signed yet it answers with the signature on
      # the version before, and this page said "You've signed".
      return redirect_to manage_sign_contract_wizard_path(@contract) unless @contract.signing_awaiting_send?

      @step = 11
      @contract.update_column(:wizard_step, [ 11, @contract.wizard_step ].max)
      @signer_person = @contract.signer_person_record
      @signer_invited = @signer_person&.email.present? &&
                        PersonInvitation.pending.exists?(email: @signer_person.email, organization: Current.organization)
      render :send # action is send_step (send is reserved), but the view is send.html.erb
    end

    # Attach a CocoScout user to the contract's contractor from the send step —
    # link an existing person (person_id) or invite one by email. Reuses the
    # org's contractor of the same name if one exists, and only creates a
    # Contractor record if the contract only had free-text contractor details.
    def link_signer
      contractor = @contract.contractor || find_or_create_contractor_for_contract

      person =
        if params[:person_id].present?
          find_person_for_attach(params[:person_id])
        elsif params[:invite_email].present?
          email = params[:invite_email].to_s.strip.downcase
          name = params[:invite_name].to_s.strip.presence || email.split("@").first
          Person.where("LOWER(email) = ?", email).first || Person.create!(name: name, email: email)
        end

      if person
        Current.organization.people << person unless Current.organization.people.include?(person)
        contractor.update!(person: person)
        @contract.update!(contractor: contractor, contractor_email: person.email.presence || @contract.contractor_email,
                          contractor_name: @contract.contractor_name.presence || person.name)
        redirect_to manage_send_contract_wizard_path(@contract), notice: "#{person.name} is attached — you can send now."
      else
        redirect_to manage_send_contract_wizard_path(@contract), alert: "Pick a person or enter an email to invite."
      end
    rescue ActiveRecord::RecordInvalid => e
      redirect_to manage_send_contract_wizard_path(@contract), alert: "Couldn't attach that person: #{e.record.errors.full_messages.to_sentence.presence || e.message}"
    end

    def save_send
      unless @contract.signer_person_record
        redirect_to manage_send_contract_wizard_path(@contract),
          alert: "Attach a CocoScout user before sending — search for them or invite them by email."
        return
      end

      signer = @contract.signer_person_record
      if @contract.send_for_signature!(expiry_days: params[:expiry_days])
        # Link the contractor to their Person now (idempotent) so a member sees the
        # contract in My Contracts right away, not only once the async job runs.
        @contract.contractor&.ensure_person!
        # Someone with no account gets the invitation to CocoScout with the
        # contract (Tim, 2026-12-10). Before the job, so the contract's own
        # email is sent to an account and is kept in the email log.
        invited = invite_signer_without_account(signer)
        # Notify the counterparty (email + in-app message) off the request thread.
        ContractSignatureRequestJob.perform_later(
          @contract.id,
          sign_contract_url(token: @contract.signing_token),
          Current.user&.id
        )
        redirect_to manage_contract_path(@contract),
                    notice: invited ? "Contract sent to #{@contract.contractor_name} for signature, with an invitation to CocoScout." : "Contract sent to #{@contract.contractor_name} for signature."
      else
        redirect_to manage_send_contract_wizard_path(@contract), alert: "This contract can't be sent yet."
      end
    end

    def activate
      @contract.allow_overlap = params[:allow_overlap] == "1"

      if tickets_problems.any?
        @step = 8
        check_activation
        @conflicts = contract_conflicts
        render :review, status: :unprocessable_content
        return
      end

      if @contract.activate!
        redirect_to manage_contract_path(@contract), notice: "Contract activated successfully!"
      else
        @step = 8
        @valid_for_activation = false
        @validation_errors = @contract.errors.full_messages
        # Re-detect conflicts so the bar (and its calendar/choices) reappears if
        # the clash showed up between page load and submit.
        @conflicts = contract_conflicts
        render :review, status: :unprocessable_content
      end
    end

    # Signed but not sent, and something needs changing (Tim, 2026-10-18):
    # an amendment goes back to its review page with the changes kept; a
    # first signing goes back to Review with the signature taken off.
    def unsign
      if @contract.amendment_pending?
        signed = @contract.signing_awaiting_send?
        @contract.reopen_pending_amendment!
        redirect_to amend_review_manage_contract_path(@contract),
                    notice: "#{'Unsigned. ' if signed}Your changes are still here: change what you need, then apply and sign again."
      elsif @contract.unsign!
        @contract.update_column(:wizard_step, 8)
        redirect_to manage_review_contract_wizard_path(@contract), notice: "Unsigned. Change what you need, then sign again."
      else
        redirect_to manage_contract_path(@contract), alert: "There's no unsent signature to take back."
      end
    end

    # Cancel in the wizard: a draft contract is deleted; a live contract in
    # the wizard for an amendment's re-signature gets the amendment thrown
    # away and stays as it was signed.
    def cancel
      if @contract.status_draft?
        @contract.destroy
        redirect_to manage_contracts_path, notice: "Contract draft discarded."
      elsif @contract.discard_pending_amendment!
        redirect_to manage_contract_path(@contract), notice: "Amendment discarded. The contract stays as it was signed."
      else
        redirect_to manage_contract_path(@contract), alert: "Nothing to discard."
      end
    end

    private

    # The org's existing contractor matching the contract's free-text name
    # (whitespace/case-insensitive — a stray trailing space once minted a
    # duplicate contractor in prod), or a fresh one if there's no match.
    # True when the invitation was sent. A failure here never stops the
    # contract, which is already out: the contractor page can invite later.
    def invite_signer_without_account(person)
      return false if person.nil? || person.user.present? || person.email.blank?

      ContractorInviter.call(person, organization: Current.organization)
      true
    rescue ActiveRecord::RecordInvalid => e
      Rails.logger.warn("Contract##{@contract.id}: the signer's invitation to CocoScout was not sent: #{e.message}")
      false
    end

    def find_or_create_contractor_for_contract
      name = @contract.contractor_name.to_s.squish.presence || "Contractor"
      Current.organization.contractors.where("LOWER(TRIM(name)) = ?", name.downcase).first ||
        Current.organization.contractors.create!(name: name, email: @contract.contractor_email)
    end

    # Derive the v2 settlement basis from the wizard's payment structure/config.
    def settlement_basis_for(structure, config)
      case structure
      when "revenue_share" then "revenue_share"
      when "flat_fee"
        config["flat_fee_direction"] == "ticket_revenue_minus_fee" ? "revenue_minus_fee" : "flat"
      else "flat"
      end
    end

    def set_contract
      @contract = Current.organization.contracts.find(params[:contract_id])
    end

    def keep_live_contract_to_signing
      return if @contract.status_draft?

      if @contract.amendment_pending?
        redirect_to manage_sign_contract_wizard_path(@contract)
      else
        redirect_to manage_contract_path(@contract)
      end
    end

    # The Tickets step is done when its question has an answer this
    # organization can still give ("On CocoScout" goes when ticketing is no
    # longer enabled).
    def tickets_step_done?
      @contract.tickets_answer.answered?
    end

    # What the Tickets step and the deal still need before the contract can
    # go on: the question answered (and its tickets entered, where the
    # organization requires them), and a deal that fits the answer.
    def tickets_problems
      @tickets_problems ||= [ @contract.tickets_answer.problem(Current.organization), @contract.deal_tickets_problem ].compact
    end

    # Review's list of what's missing: the contract's own checks, then the
    # Tickets step's.
    def check_activation
      @contract_comps_words = contract_comps_words
      valid = @contract.valid_for_activation?
      @validation_errors = (valid ? [] : @contract.errors.full_messages) + tickets_problems
      @valid_for_activation = @validation_errors.empty?
    end

    # Everything the Tickets screen shows. answer: what was just sent, when
    # the step is shown again with a problem; otherwise what the contract
    # stores, or, before it has an answer, a start from the production it's
    # for (its own answer and its ticket tiers) or "On CocoScout".
    def load_tickets_step(answer = nil)
      organization = Current.organization
      @offered = ContractTicketsAnswer.offered(organization)
      @tickets = answer || @contract.tickets_answer
      @tickets = suggested_tickets_answer unless @tickets.answered? || answer
      @offers_mailing_list = params.key?(:offers_mailing_list) ? params[:offers_mailing_list] != "0" : @contract.offers_mailing_list
      @tiers_required = organization.contracts_require_tickets?
      @contract_comps_words = contract_comps_words
    end

    def contract_comps_words
      ContractTicketsAnswer.contract_comps_words(Current.organization)
    end

    # A draft with no answer yet starts from its production's: an existing
    # production that already says where its tickets are, with its ticket
    # tiers when they're on CocoScout. A new production starts on CocoScout
    # when ticketing is enabled, and with nothing chosen when it isn't.
    def suggested_tickets_answer
      production = linkable_productions.find_by(id: @contract.draft_data["link_production_id"])
      enabled = Current.organization.ticketing_enabled?
      mode = production&.tickets_mode
      answer = if mode == "elsewhere" then "elsewhere"
      elsif mode == "none" then "none"
      elsif enabled then "cocoscout"
      end
      active = (production.production_ticketing.ticket_tiers.active.reject(&:bundle_of_tier_id) if answer == "cocoscout" && production&.production_ticketing)
      # A production priced Pay what you can carries its way and minimum (Tim, 2026-12-19).
      pwyc = active&.find(&:pay_what_you_can?)
      tiers = active&.reject(&:pay_what_you_can?)&.map do |tier|
        { "name" => tier.name, "price" => (tier.price_cents.to_i / 100.0), "quantity" => tier.quantity }
      end
      ContractTicketsAnswer.new(answer: answer, url: (production&.tickets_url if answer == "elsewhere"),
                                tiers: tiers || [], discounts: [], open_sales: true,
                                pricing: pwyc ? "pay_what_you_can" : "fixed", minimum_cents: pwyc&.price_cents.to_i, quantity: pwyc&.quantity)
    end

    # Proactive scheduling-conflict detection for the review step.
    def contract_conflicts
      @contract_conflicts ||= ContractBookingConflicts.new(@contract)
    end

    # Remember whether the producer chose to schedule over a conflict, so the
    # decision survives to activation/signing (where the rentals are created).
    def persist_overlap_override(override)
      @contract.update_column(:draft_data, @contract.draft_data.merge("allow_overlap" => override))
    end

    # Persist a fresh draft seeded with the contractor's snapshot. Used both by the
    # normal create flow and the skip-the-picker path from a contractor's page.
    # Production name + signing mode are chosen in the next two "About" steps.
    def build_draft_for(contractor)
      reusable_bare_draft_for(contractor) || Current.organization.contracts.create(
        contractor_id: contractor.id,
        contractor_name: contractor.name,
        contractor_email: contractor.email,
        contractor_phone: contractor.phone,
        contractor_address: contractor.address,
        status: :draft,
        wizard_step: 2
      )
    end

    # A draft the wizard minted but nobody ever touched: still on step 2 with no
    # name and no banked data. Re-entering the wizard for the same contractor
    # lands back in it instead of stacking up identical clones.
    def reusable_bare_draft_for(contractor)
      Current.organization.contracts.status_draft
        .where(contractor_id: contractor.id, wizard_step: 2, production_name: nil)
        .where("draft_data = '{}'::jsonb")
        .order(:created_at)
        .first
    end

    # Productions a new contract can attach to instead of creating a duplicate.
    # Productions that already carry a contract ARE included — a production can
    # be the subject of several contracts over time (e.g. a new contract
    # extending the same show with the same or a different contractor). So are
    # archived ones, listed after the active ones: a finished contract archives
    # its production, and the next contract for the same show brings it back
    # (Contract#activate! unarchives it).
    def linkable_productions
      Current.organization.productions.order(Arel.sql("archived_at IS NOT NULL"), :name)
    end

    def contractor_params
      permitted = params.require(:contract).permit(
        :contractor_id, :contractor_name, :production_name, :contractor_email, :contractor_phone, :contractor_address
      )

      # If contractor_id is provided, sync the contractor info
      if permitted[:contractor_id].present?
        contractor = Current.organization.contractors.find_by(id: permitted[:contractor_id])
        if contractor
          permitted[:contractor_name] = contractor.name if permitted[:contractor_name].blank?
          permitted[:contractor_email] ||= contractor.email
          permitted[:contractor_phone] ||= contractor.phone
          permitted[:contractor_address] ||= contractor.address
        end
      end

      permitted
    end

    # Writes the staged people under "people" (and retires a pre-2026-10-17
    # draft's "team" key, which Contract#draft_people still reads).
    def stage_people!(people)
      @contract.draft_data = @contract.draft_data.except("team").merge("people" => people)
      @contract.save!
    end

    def same_person?(a, b)
      (a["user_id"].present? && a["user_id"].to_i == b["user_id"].to_i) || (a["email"].present? && a["email"] == b["email"]) ||
        (a["person_id"].present? && a["person_id"].to_i == b["person_id"].to_i)
    end

    # The contract's signer, suggested first: the person it's sent to when
    # they have an account, else an invitation to the contractor's email.
    def stage_suggested_person!
      person = @contract.signer_person_record
      email = (person&.email.presence || @contract.contractor_email).to_s.strip.downcase
      entry = if person&.user_id
        { "user_id" => person.user_id, "name" => person.name, "suggested" => true }
      elsif email.match?(URI::MailTo::EMAIL_REGEXP)
        { "email" => email, "name" => (person&.name.presence || @contract.contractor_name.presence), "suggested" => true }
      end
      stage_people!([ entry ].compact)
    end

    def wizard_step_path(step)
      case step
      when PEOPLE_STEP then manage_people_contract_wizard_path(@contract)
      when 1, 2 then manage_bookings_contract_wizard_path(@contract)
      when TICKETS_STEP then manage_tickets_contract_wizard_path(@contract)
      when 4 then manage_payments_contract_wizard_path(@contract)   # Financials
      when 5 then manage_tickets_contract_wizard_path(@contract)    # the old Ticketing step
      when 6 then manage_tech_contract_wizard_path(@contract)       # Services
      when 7 then manage_documents_contract_wizard_path(@contract)
      when 8 then manage_review_contract_wizard_path(@contract)
      when 9 then manage_prepare_contract_wizard_path(@contract)
      when 10 then manage_sign_contract_wizard_path(@contract)
      when 11 then manage_send_contract_wizard_path(@contract)
      else manage_bookings_contract_wizard_path(@contract)
      end
    end

    def generate_bookings_from_rules(rules)
      return [] if rules.blank?

      # Handle both new multi-rule format and legacy single-rule format
      rules_array = if rules["rules"].is_a?(Array)
        rules["rules"]
      elsif rules["mode"].present?
        [ rules ] # Legacy single rule
      else
        []
      end

      all_bookings = []

      rules_array.each do |rule|
        all_bookings.concat(generate_bookings_from_single_rule(rule))
      end

      # Sort all bookings by start time
      all_bookings.sort_by { |b| b["starts_at"].to_s }
    end

    def generate_bookings_from_single_rule(rule)
      return [] if rule.blank?

      bookings = []
      mode = rule["mode"]

      if mode == "single"
        # Single event - just one booking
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
          "event_type" => rule["event_type"] || "show"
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
        # Generate recurring bookings based on pattern
        location_id = rule["location_id"]
        space_id = rule["space_id"]
        frequency = rule["frequency"] || "weekly"
        day_of_week = (rule["day_of_week"] || "5").to_i
        time = rule["time"] || "19:00"
        duration = rule["duration"] || "2"
        start_date = Date.parse(rule["start_date"]) rescue Date.current
        end_date = Date.parse(rule["end_date"]) rescue (start_date + 3.months)
        notes = rule["notes"]

        # For monthly_day frequency, get the ordinal and day of week
        week_ordinal = (rule["week_ordinal"] || "1").to_i
        monthly_day_of_week = (rule["monthly_day_of_week"] || day_of_week).to_i

        # Find the first occurrence of the day of week on or after start_date
        current_date = start_date

        case frequency
        when "daily"
          # Start on start_date for daily
        when "monthly_day"
          # Find the Nth weekday of the current month
          current_date = find_nth_weekday_of_month(start_date.year, start_date.month, monthly_day_of_week, week_ordinal)
          # If that date is before start_date, go to next month
          if current_date < start_date
            next_month = start_date.next_month
            current_date = find_nth_weekday_of_month(next_month.year, next_month.month, monthly_day_of_week, week_ordinal)
          end
        when "monthly_date"
          # Use start_date's day of month each month
          # current_date stays as start_date
        else
          # weekly, biweekly - find the right day of week
          until current_date.wday == day_of_week
            current_date += 1.day
          end
        end

        # Generate bookings until end_date (with a safety limit of 52)
        max_events = 52
        count = 0
        event_time = rule["event_time"] # Optional different time for actual event start
        event_end_time = rule["event_end_time"] # Optional different time for actual event end

        while current_date <= end_date && count < max_events
          # Use Time.zone.parse to ensure correct timezone (not UTC)
          starts_at = Time.zone.parse("#{current_date} #{time}")

          booking = {
            "location_id" => location_id,
            "space_id" => space_id,
            "starts_at" => starts_at.iso8601,
            "duration" => duration,
            "notes" => notes,
            "event_type" => rule["event_type"] || "show"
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

          # Advance to next occurrence
          case frequency
          when "daily"
            current_date += 1.day
          when "weekly"
            current_date += 1.week
          when "biweekly"
            current_date += 2.weeks
          when "monthly_day"
            # Same ordinal weekday next month (e.g., 2nd Friday)
            next_month = current_date.next_month
            current_date = find_nth_weekday_of_month(next_month.year, next_month.month, monthly_day_of_week, week_ordinal)
          when "monthly_date"
            # Same day of month
            current_date = current_date.next_month
          end
        end
      end

      bookings
    end

    # Helper to find the Nth weekday of a month (e.g., 2nd Friday)
    # week_ordinal: 1=first, 2=second, 3=third, 4=fourth, 5=last
    def find_nth_weekday_of_month(year, month, wday, ordinal)
      first_of_month = Date.new(year, month, 1)

      if ordinal == 5
        # "Last" - find the last occurrence
        last_of_month = first_of_month.end_of_month
        target = last_of_month
        until target.wday == wday
          target -= 1.day
        end
        target
      else
        # Find the first occurrence of the weekday
        target = first_of_month
        until target.wday == wday
          target += 1.day
        end
        # Add weeks to get to the Nth occurrence
        target += (ordinal - 1).weeks
        target
      end
    end
  end
end
