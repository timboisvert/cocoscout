# frozen_string_literal: true

class Contract < ApplicationRecord
  # Each date's own terms: Review the dates (see the concern).
  include ContractDateTerms
  include ContractPaymentPlan
  include ContractRevenueGuarantee

  # An amendment tried to remove a night people hold tickets for.
  class TicketsSoldError < StandardError; end

  belongs_to :organization
  belongs_to :contractor, optional: true

  has_many :contract_documents, dependent: :destroy
  has_many :contract_payments, dependent: :destroy
  has_many :space_rentals, dependent: :destroy
  # A contract going live, or being cancelled, puts its rentals on the
  # organization's Google Calendar or takes them off.
  after_commit :keep_google_calendar, if: :saved_change_to_status?
  # A contract that has just gone live is offered to its contractor to
  # connect, when they run an organization of their own (ContractConnections.offer!).
  after_commit :offer_to_connect, if: -> { saved_change_to_status? && status_active? }
  after_commit :place_with_contractor, if: -> { saved_change_to_signing_state? && signing_out_for_signature? }
  # A live contract sold on CocoScout offers its contractor's mailing list at
  # checkout: the list is made here if there isn't one (ContractMailingLists).
  after_commit :offer_mailing_list, if: -> { status_active? && (saved_change_to_status? || saved_change_to_offers_mailing_list? || saved_change_to_draft_data?) }
  has_many :ticket_listings, dependent: :nullify
  # A contract is FOR one production (the real-world show). A production can be the
  # subject of many contracts over time — see Production#contracts.
  belongs_to :production, optional: true
  # The template whose wording rendered this contract's signable document (only
  # set for e-sign contracts; offline contracts never pick one).
  belongs_to :contract_template, optional: true
  has_many :course_offerings, dependent: :nullify
  has_many :contract_signatures, dependent: :destroy
  has_many :contract_versions, dependent: :destroy
  has_many :contract_appendixes, dependent: :destroy
  # The people the contractor brings (docs/contract_people_plan.md): the
  # contractor's visibility on My, never a production permission. The
  # contractor's own person isn't a row here; Contract.for_people counts both.
  has_many :contract_people, dependent: :destroy
  # What the contractor has asked about its dates (ContractDateRequests).
  has_many :date_requests, class_name: "ContractDateRequest", dependent: :destroy
  # Connecting it to the contractor's own organization (ContractConnections).
  has_many :connections, class_name: "ContractConnection", dependent: :destroy
  has_many :people, through: :contract_people

  # The contracts these people are on: as the contractor's person or as a
  # contract person. Status is the caller's to filter (My Contracts shows a
  # draft out for signature; sales access never does).
  scope :for_people, ->(people_ids) {
    where(contractor_id: Contractor.where(person_id: people_ids).select(:id))
      .or(where(id: ContractPerson.where(person_id: people_ids).select(:contract_id)))
  }
  scope :visible_to, ->(user) { for_people(user.people.select(:id)) }

  # Status enum
  enum :status, {
    draft: "draft",
    active: "active",
    completed: "completed",
    cancelled: "cancelled"
  }, default: :draft, prefix: :status

  # How this contract's signature is handled. :offline is the classic behavior
  # (signed elsewhere, PDF optionally uploaded) and the default for every existing
  # contract. :esign engages CocoScout's native create → send → sign → PDF flow.
  enum :signing_mode, {
    offline: "offline",
    esign: "esign"
  }, default: :offline, prefix: :signing_mode

  # Native-signing lifecycle (esign contracts only):
  #   unsent → awaiting_send → out_for_signature → executed
  # unsent: still being prepared/signed by the org side (wizard Prepare/Sign steps).
  # awaiting_send: the org has signed; the document is locked and ready to send.
  # out_for_signature: sent to the counterparty. executed: they signed.
  # Independent of :status (draft/active/…) — execution auto-activates the contract.
  enum :signing_state, {
    unsent: "unsent",
    awaiting_send: "awaiting_send",
    out_for_signature: "out_for_signature",
    executed: "executed"
  }, default: :unsent, prefix: :signing

  validates :contractor_name, presence: true

  # Merge tokens a template can drop inside its own wording to place deal content
  # inline, instead of relying on the Deal Terms schedule appended at the end.
  # {{license_schedule}} → the dates/stage/rent grid; {{services}} → the service
  # line items. When a template uses either, the appended block is suppressed so
  # nothing is duplicated — see #render_document_for.
  # A "weekly" settlement period runs Monday to Sunday, due the Monday after.
  # The app's week starts on Sunday (config.beginning_of_week, 2026-11-24),
  # but payments on existing contracts are dated by these weeks, so they
  # keep their own start; contract_payments_controller.js computes the same.
  SETTLEMENT_WEEK_STARTS_ON = :monday

  LICENSE_SCHEDULE_TOKEN = "{{license_schedule}}"
  SERVICES_TOKEN = "{{services}}"
  APPENDIXES_TOKEN = "{{appendixes}}"

  # Ways money can reach us that aren't the online pay link. This is POLICY for
  # the payer: the contract says which of these they may use, and that's what
  # they're told (pay page, reminders). Nothing on the contract means the only
  # way they're shown is through CocoScout. It never gates recording — money
  # that arrived is a fact, and a manager records it however it came (see
  # ContractPayment::RECEIVED_PAYMENT_METHODS).
  OFFLINE_PAYMENT_METHODS = %w[check bank_transfer cash zelle venmo].freeze

  # Labels for the offline methods, in the order they're offered.
  OFFLINE_PAYMENT_METHOD_LABELS = {
    "check" => "Check",
    "bank_transfer" => "Bank transfer",
    "cash" => "Cash",
    "zelle" => "Zelle",
    "venmo" => "Venmo"
  }.freeze

  # Callbacks to sync contractor data
  before_save :sync_contractor_info

  # Scopes
  scope :recent, -> { order(created_at: :desc) }
  scope :upcoming, -> { status_active.where("contract_end_date >= ?", Date.current).order(:contract_start_date) }
  scope :past, -> { where("contract_end_date < ?", Date.current).order(contract_end_date: :desc) }

  # The Contracts page's search: the contractor, the production (its name on
  # the contract or the production's own), or the contractor's email.
  scope :matching, ->(query) do
    words = query.to_s.strip
    next all if words.blank?

    like = "%#{sanitize_sql_like(words)}%"
    left_joins(:production).where(
      "contracts.contractor_name ILIKE :q OR contracts.production_name ILIKE :q OR " \
      "contracts.contractor_email ILIKE :q OR productions.name ILIKE :q", q: like
    )
  end
  # Contracts sitting in these people's court: the org has signed and sent
  # them, and they haven't signed back yet.
  scope :awaiting_signature_of, ->(person_ids) do
    joins(:contractor).where(contractors: { person_id: person_ids }, signing_state: :out_for_signature)
  end

  # Allow overlap flag - when true, skip overlap validation on space rentals
  attr_accessor :allow_overlap

  # Lifecycle methods
  def activate!
    activated = false

    # Lock the row for the whole activation so two concurrent activate requests
    # (double-click, or the wizard + money endpoints firing together) can't both
    # pass the draft check and each create a duplicate production/shows/payments.
    # The second caller blocks here, then sees status == active and no-ops.
    with_lock do
      next unless status_draft?
      next unless valid_for_activation?

      create_records_from_draft!

      update!(
        status: :active,
        activated_at: Time.current
        # Keep draft_data - it contains the full contract config (services, payment_config, etc.)
      )
      activated = true
    end

    activated
  rescue ActiveRecord::RecordInvalid => e
    errors.add(:base, e.message)
    false
  end

  def complete!
    return false unless status_active?

    transaction do
      update!(
        status: :completed,
        completed_at: Time.current
      )

      # Archive the production only if no OTHER active contract still uses it
      # (a production can be shared by several contracts over time).
      if production && production.contracts.status_active.where.not(id: id).none? && !production.archived?
        production.update!(archived_at: Time.current)
      end
    end

    true
  end

  # Reverse a completion so the contract can be extended again — e.g. a teacher
  # ran a course in June and you now want to add August dates and reuse the
  # contract. Flips completed → active and un-archives the production that was
  # archived on completion, so amending (and selecting it for a new course) works.
  def reopen!
    return false unless status_completed?

    transaction do
      update!(status: :active, completed_at: nil)
      production.update!(archived_at: nil) if production&.archived?
    end

    true
  end

  def cancel!(delete_events: false)
    return false if status_cancelled?

    transaction do
      if delete_events
        # Remove only THIS contract's shows (the production may be shared with
        # other contracts, so we never destroy the whole production here).
        # Unlink referencing payments first — contract_payments.show_id has a FK
        # that blocks deleting a referenced show (and those payments may belong
        # to other contracts, so we drop the link, not the payment).
        show_ids = contract_shows.pluck(:id)
        ContractPayment.where(show_id: show_ids).update_all(show_id: nil) if show_ids.any?
        # Suppress the per-show payment sync while destroying — it re-links a
        # payment to the show being deleted, violating the FK we just cleared.
        Show.without_contract_payment_sync { contract_shows.destroy_all }
      else
        # One at a time, so each date's own callbacks run (sign-ups close,
        # Google Calendar, linked copies, ShowChanges).
        contract_shows.where(canceled: false).find_each { |show| show.update!(canceled: true) }
      end

      update!(
        status: :cancelled,
        cancelled_at: Time.current
      )
    end

    true
  end

  # ─── Native e-signature ─────────────────────────────────────────────────────

  # The counterparty's CocoScout member Person, if they already have a login — so
  # we can tell them the contract will also appear in their My Contracts. Resolves
  # the linked contractor Person, else matches an org Person by email; returns it
  # only when it's a real member (has a user account). Never creates anything.
  def signer_member_person
    person = contractor&.person
    person ||= organization.people.where("LOWER(email) = ?", contractor_email.to_s.downcase).first if contractor_email.present?
    person if person&.user_id.present?
  end

  def signer_is_member?
    signer_member_person.present?
  end

  # The CocoScout Person this contract is (or would be) sent to — the contractor's
  # linked person, else an org person matching the contractor email. Unlike
  # #signer_member_person this doesn't require them to have accepted a login yet;
  # it's the "is there a CocoScout user attached?" gate for sending.
  def signer_person_record
    return contractor.person if contractor&.person
    return nil if contractor_email.blank?

    organization.people.where("LOWER(email) = ?", contractor_email.to_s.downcase).first
  end

  # Of the CURRENT version — an internal-correction version carries the last
  # signed version's signatures forward for display.
  def organization_signature
    current_version&.effective_signatures&.find(&:role_organization?)
  end

  def contractor_signature
    current_version&.effective_signatures&.find(&:role_contractor?)
  end

  # The generated (or uploaded) signed-contract PDF, if one is attached. Uses the
  # loaded association (so a preloaded index doesn't re-query per card).
  # The last fully executed version's PDF. While a newer version is out for
  # re-signature it must still return the previous one, or the page claims the
  # PDF is perpetually "being generated".
  def signed_pdf_document
    latest_executed_version&.pdf_document ||
      contract_documents.to_a.select { |d| d.document_type == "signed_contract" && d.contract_version_id.nil? }
                        .detect { |d| d.file.attached? }
  end

  # Kick off signed-PDF generation if this is executed but has none yet. Safe to
  # call from a view/GET — the job is idempotent and no-ops when a PDF exists.
  def ensure_signed_pdf!
    version = latest_executed_version
    GenerateContractPdfJob.perform_later(id, version.id) if version && version.pdf_document.nil?
  end

  # Mint a fresh public signing token (rotates any prior one — an old link dies).
  def regenerate_signing_token!
    update!(signing_token: SecureRandom.urlsafe_base64(24))
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  # Prepare (wizard "Prepare" step): lock in the template whose wording will render
  # the document. The producer previews the rendered contract before this. Idempotent
  # — they can re-pick and re-preview until they sign.
  def prepare_for_signature!(template:)
    raise ArgumentError, "not an e-sign contract" unless signing_mode_esign?
    raise ArgumentError, "template required" if template.nil?
    return false if signing_executed? || signing_out_for_signature?

    update!(contract_template: template)
    true
  end

  # Org signs (wizard "Sign" step): the org's own deliberate signature, stamped with
  # the producer + timestamp + IP, over the locked document snapshot. Moves the
  # contract to awaiting_send — nothing has gone to the counterparty yet.
  def sign_by_org!(signer_name:, signed_by:, request:)
    raise ArgumentError, "choose a template first" if contract_template.nil?
    return false if signing_executed? || signing_out_for_signature?

    transaction do
      # Cut (or refresh) the version this signature is against, and sign THAT
      # text — the two must be byte-identical, so never render twice.
      # An amendment waiting on signature keeps its own version, signed
      # before or not: a new one would leave the staged changes behind.
      reuse = current_version&.refreshable? || amendment_pending?
      version = reuse ? refresh_version!(current_version) : cut_version!(requires_signature: true, created_by: signed_by)
      snapshot = version.content_snapshot
      # Scoped to this version. Unscoped, re-signing v2 would delete v1's
      # historical signature — the whole point of keeping versions.
      version.contract_signatures.role_organization.destroy_all
      version.contract_signatures.create!(
        contract: self,
        signer_role: "organization",
        signer_name: signer_name.presence || signed_by&.person&.name.presence || organization.name,
        signer_email: signed_by&.person&.email.presence || signed_by&.email_address,
        signed_by_user: signed_by,
        person: signed_by&.person,
        signed_at: Time.current,
        ip_address: request&.remote_ip,
        user_agent: request&.user_agent&.truncate(500),
        content_snapshot: snapshot,
        contract_template: contract_template,
        template_version: contract_template.version
      )
      update!(signing_state: :awaiting_send)
    end
    true
  end

  # Send (wizard "Send" step): the org has signed; now mint a fresh link and put it
  # out for the counterparty to sign. (Templated email + in-app message are enqueued
  # by the caller.)
  def send_for_signature!(expiry_days: nil)
    return false unless signing_awaiting_send?

    regenerate_signing_token!
    update!(signing_state: :out_for_signature, sent_for_signature_at: Time.current)
    # Record which token this version went out with, so a link the counterparty
    # kept can be recognised as superseded rather than dying as "invalid" — and
    # start its clock.
    days = (expiry_days.presence || organization.signature_expiry_days).to_i
    current_version&.update!(
      signing_token: signing_token,
      sent_for_signature_at: Time.current,
      signature_due_at: days.days.from_now.end_of_day,
      expired_at: nil,
      last_nudged_at: nil,
      nudge_count: 0
    )
    true
  end

  # Pull back a sent-but-unsigned request: the link dies. The org's signature and
  # locked document are kept, so it drops back to awaiting_send — re-send in one
  # click, or step back to change the data / template and re-sign first.
  def revoke_signing!
    return false unless signing_out_for_signature?

    update!(signing_state: :awaiting_send, signing_token: nil, sent_for_signature_at: nil)
    current_version&.update!(signing_token: nil, sent_for_signature_at: nil)
    true
  end

  # The deadline passed. The link dies and the request drops back to
  # ready-to-send — the org's signature, the locked document and any staged
  # amendment all survive, so re-sending is one click rather than a rebuild.
  def expire_signature_request!
    return false unless signing_out_for_signature?

    transaction do
      update!(signing_state: :awaiting_send, signing_token: nil, sent_for_signature_at: nil)
      current_version&.update!(expired_at: Time.current, signing_token: nil)
    end
    true
  end

  # Counterparty agrees on the public sign page → contract is executed. Both
  # parties' snapshots are the identical document the org sent. Executing an
  # esign contract also activates it (creates its operational records).
  def execute_by_signature!(signer_name:, signer_email:, request:, person: nil)
    return false unless signing_out_for_signature?

    transaction do
      version = current_version || cut_version!(requires_signature: true)
      snapshot = version.content_snapshot
      version.contract_signatures.role_contractor.destroy_all
      version.contract_signatures.create!(
        contract: self,
        signer_role: "contractor",
        signer_name: signer_name,
        signer_email: signer_email,
        person: person,
        signed_at: Time.current,
        ip_address: request.remote_ip,
        user_agent: request.user_agent&.truncate(500),
        content_snapshot: snapshot,
        contract_template: contract_template,
        template_version: contract_template&.version
      )
      version.update!(executed_at: Time.current)
      # This is the moment a staged amendment becomes real. Until now the live
      # contract described the deal actually in force; their signature is what
      # changes it.
      if version.staged_amendment.present?
        apply_amendment!(version.staged_amendment, force_overlap: version.force_overlap?)
        clear_amend_data
      end
      # Keep the token alive after execution so the signer can return to their
      # link for the signed PDF; only revoke nulls it.
      update!(signing_state: :executed, executed_at: executed_at || Time.current)
    end

    # Best-effort: a fully-signed contract becomes operational. If activation
    # can't complete (e.g. a booking conflict), it stays executed-but-draft for
    # the producer to resolve — the signature record is already safe.
    activate! if status_draft?
    # Generate the signed PDF off the request thread.
    GenerateContractPdfJob.perform_later(id)
    # Tell the org's chosen managers it was signed (in-app message only).
    ContractSignedNotificationJob.perform_later(id)
    true
  end

  # The merge values a contract template renders against.
  def signing_variables
    {
      contractor_name: contractor_name,
      organization_name: organization.name,
      production_name: production_name.presence || production&.name,
      contract_start_date: contract_start_date&.strftime("%B %-d, %Y"),
      contract_end_date: contract_end_date&.strftime("%B %-d, %Y"),
      current_date: Date.current.strftime("%B %-d, %Y")
    }
  end

  # The full signable document for the locked template: the wording (merge-filled)
  # followed by a system-generated "Deal Terms" schedule so the concrete
  # dates/money/services are always accurate regardless of what the author wrote.
  def render_signable_document
    render_document_for(contract_template)
  end

  # Same, for an arbitrary template — used to preview before locking one in.
  # Interpolate (don't use +) so the safe template HTML and the Deal Terms HTML are
  # joined as plain strings and neither half gets auto-escaped; mark the whole safe.
  #
  # If the template drops an inline token ({{license_schedule}} and/or {{services}})
  # in its wording, it's placing that deal content itself, so we fill the tokens
  # inline (raw HTML, not escaped) and skip the appended Deal Terms block — the
  # template's prose already carries the money terms. Templates without any inline
  # token keep the classic append. gsub is a no-op when a token is absent, so both
  # substitutions run unconditionally.
  def render_document_for(template)
    body = template ? template.render_content(signing_variables).to_s : ""
    uses_inline = body.include?(LICENSE_SCHEDULE_TOKEN) || body.include?(SERVICES_TOKEN)
    uses_appendix_token = body.include?(APPENDIXES_TOKEN)
    body = body.gsub(LICENSE_SCHEDULE_TOKEN, license_schedule_html)
    body = body.gsub(SERVICES_TOKEN, license_services_html)
    body = body.gsub(APPENDIXES_TOKEN, appendixes_html)
    main = uses_inline ? body : "#{body}#{deal_terms_html}"
    # Appended last unless the template placed them itself. "Above the signature
    # block" comes free: the signatures aren't part of the body — the signing
    # page and ContractPdf both render them after it.
    (uses_appendix_token ? main : "#{main}#{appendixes_html}").html_safe
  end

  # The appendixes as document HTML. Escaped titles; bodies are ActionText,
  # already sanitised.
  def appendixes_html
    sections = contract_appendixes.ordered.to_a
    return "" if sections.empty?

    parts = sections.map do |appendix|
      "<hr><h3>#{ERB::Util.html_escape(appendix.heading)}</h3>#{appendix.body_html}"
    end
    parts.join
  end

  # Draft data helpers
  def draft_bookings
    draft_data["bookings"] || []
  end

  # The schedule the signable document describes. Before activation the only
  # schedule is the creation wizard's draft bookings; once the contract is
  # live, its space rentals are the truth — every amendment (dates moved or
  # dropped, nights added) edits those and never the draft, so a document
  # built from the draft would send the original dates out for re-signature.
  # Shaped like draft bookings so the license grid reads either the same way.
  # The kind of event the contract's nights are unless one names its own.
  def default_event_type
    (draft_data["production"] || {})["event_type"].presence || "show"
  end

  def document_bookings
    return draft_bookings if status_draft?

    event_type = default_event_type
    # Fresh queries, not the cached associations: an amendment being previewed
    # has just rewritten these rows inside a savepoint.
    SpaceRental.where(contract_id: id).order(:starts_at).includes(:shows).map do |rental|
      # What kind of night it is and any terms of its own are its show's: a
      # rehearsal listed as a show would read the show's share of the tickets.
      show = rental.shows.min_by { |s| [ s.canceled? ? 1 : 0, s.date_and_time ] }
      {
        "starts_at" => rental.starts_at.iso8601,
        "ends_at" => rental.ends_at&.iso8601,
        "location_id" => rental.location_id,
        "location_space_id" => rental.location_space_id,
        "event_starts_at" => rental.event_starts_at&.iso8601,
        "event_ends_at" => rental.event_ends_at&.iso8601,
        "event_type" => show&.event_type || event_type,
        "contract_terms" => terms_for(show)
      }
    end
  end

  # The show's own times inside a booking, when it runs at its own time (the
  # rental 12:00 to 3:00 PM, the show 12:30 to 2:00 PM): { starts_at:, ends_at: },
  # or nil when the show fills the booking. Every list of a contract's dates
  # says it, so it's confirmed along the way and lands on the document (Tim,
  # 2026-11-20).
  def booking_show_times(booking)
    starts = parse_booking_time(booking["starts_at"])
    return nil unless starts

    ends = booking_end(booking, starts)
    show_start = parse_booking_time(booking["event_starts_at"]) || starts
    show_end = parse_booking_time(booking["event_ends_at"]) || ends
    return nil if show_start == starts && show_end == ends

    { starts_at: show_start, ends_at: show_end }
  end

  # What is wrong with the first date whose show starts before its space is
  # held or ends after it, in words, or nil when every show fits. A date like
  # that can't be put on the calendar, so the steps that take dates refuse it
  # (Arachne/Athena, 2026-12-30: held 6:00 to 8:00 PM, the show until 9:00 PM,
  # and the signed contract never became active).
  def show_outside_hold_words(bookings = draft_bookings)
    Array(bookings).each do |booking|
      starts = parse_booking_time(booking["starts_at"])
      ends = starts && booking_end(booking, starts)
      next unless starts && ends

      show_start = parse_booking_time(booking["event_starts_at"])
      show_end = parse_booking_time(booking["event_ends_at"])
      day = starts.strftime("%A, %B %-d, %Y")
      clock = ->(time) { time.strftime("%-l:%M %p") }
      if show_start && show_start < starts
        return "The show on #{day} starts at #{clock.(show_start)}, but the space is held from #{clock.(starts)}. " \
               "Hold the space from an earlier time, or start the show later."
      elsif (late = [ show_start, show_end ].compact.select { |time| time > ends }.max)
        word = late == show_end ? "ends" : "starts"
        return "The show on #{day} #{word} at #{clock.(late)}, but the space is held only until #{clock.(ends)}. " \
               "Hold the space for longer, or end the show sooner."
      end
    end
    nil
  end

  # Both sides signed, and the dates still could not be put on the calendar.
  def signed_but_not_active?
    status_draft? && signing_executed?
  end

  # "Show starts 12:30 PM and ends 2:00 PM", or nil when the show fills the booking.
  def booking_show_time_words(booking)
    times = booking_show_times(booking)
    return nil unless times

    start = times[:starts_at].strftime("%-l:%M %p")
    times[:ends_at] ? "Show starts #{start} and ends #{times[:ends_at].strftime('%-l:%M %p')}" : "Show starts #{start}"
  end

  # Same idea for the money: the live payment rows (cancelled ones are
  # history) once the contract is active, the wizard's draft payments before.
  def document_payments
    return billed_draft_payments if status_draft?

    ContractPayment.where(contract_id: id).where.not(status: "cancelled").order(:due_date, :id).includes(:show).map do |payment|
      {
        "description" => payment.description,
        "amount" => payment.amount.to_f,
        "amount_tbd" => payment.amount_tbd?,
        "due_date" => payment.due_date&.iso8601,
        "direction" => payment.direction,
        # For the license grid, which is about the rent: the services and
        # other payments folded into this one, and whether it is rent at all.
        "folded" => payment.components_total,
        "not_rent" => billed_beside_the_rent?(payment)
      }
    end
  end

  # A charge the document already states somewhere else: a service (Booth
  # Tech), a date with its own rate (a rehearsal), or what a night's ticket
  # sales came to. Signing and amending make these payment rows due on the
  # show's date, and the Rent column read them as that date's rent: $75 of
  # Booth Tech on a 60/40 split (Tim, 2026-12-16).
  def billed_beside_the_rent?(payment)
    return true if service_charge?(payment)

    rated = draft_event_rates.map { |rate| EventTypes.labels[rate["event_type"]] || rate["event_type"].to_s.titleize }
    return true if rated.any? { |name| payment.description.to_s.start_with?("#{name} — ") }

    (revenue_share? || ticket_revenue_minus_fee?) && settlement_payment?(payment)
  end

  def draft_booking_rules
    draft_data["booking_rules"] || {}
  end

  def draft_payments
    draft_data["payments"] || []
  end

  def draft_payment_structure
    draft_data["payment_structure"] || "flat_fee"
  end

  def draft_payment_config
    draft_data["payment_config"] || {}
  end

  def draft_ticketing
    draft_data["ticketing"] || {}
  end

  # Discount codes on a ticketing hash, as an array. Ticketing used to hold one
  # `discount`; it now holds a `discounts` list. Normalizes either shape so
  # readers don't have to care which a given contract was saved with.
  def self.ticketing_discounts(ticketing)
    ticketing ||= {}
    list = ticketing["discounts"]
    return list if list.is_a?(Array) && list.any?

    single = ticketing["discount"]
    single.is_a?(Hash) && single["code"].present? ? [ single ] : []
  end

  # Per-contract service line items: [{ "name", "quantity", "unit_price", "direction" }].
  def draft_services
    draft_data["services"] || []
  end

  # --- Rates for non-ticketed events ------------------------------------------
  #
  # The deal (revenue share, flat fee, tickets minus a fee) covers the
  # ticketed nights. Each non-ticketed kind of event on the same contract —
  # rehearsals, meetings — can carry its own simple rate instead: "they pay
  # us $50 per rehearsal", taken out of their ticket share or billed
  # directly. Stored in draft_payment_config["event_rates"]:
  #   [{ "event_type" => "rehearsal", "unit" => "per_event" | "hourly",
  #      "amount" => 50.0, "direction" => "incoming" | "outgoing",
  #      "settlement" => "payout_deduction" | "direct" }]
  # A rated event type is outside the deal entirely (see #deal_shows_scope):
  # no ticket settlement, no share of a per-show fee. Billing rides the
  # per-event services machinery (#event_rate_service_lines).
  EVENT_RATE_UNITS = %w[per_event hourly].freeze

  def draft_event_rates
    Array(draft_payment_config["event_rates"])
  end

  # Wizard/amend form rows → stored rates. Only non-ticketed event types, only
  # a positive amount; "taken out of their share" only for money they owe us.
  def self.normalize_event_rates(rows)
    raw = rows.respond_to?(:values) ? rows.values : Array(rows)
    raw.filter_map do |row|
      row = row.to_unsafe_h if row.respond_to?(:to_unsafe_h)
      row = row.to_h.stringify_keys
      # The form sends mode "deal" for a type that's simply part of the deal.
      next if row.key?("mode") && row["mode"] != "own"

      type = row["event_type"].to_s
      next unless EventTypes.non_revenue_event_types.include?(type)

      amount = row["amount"].to_s.delete("$,").to_f.round(2)
      next unless amount.positive?

      direction = row["direction"] == "outgoing" ? "outgoing" : "incoming"
      # "prepaid": paid ahead in the deal's payments (ContractPaymentPlan).
      settlement = direction == "incoming" && row["settlement"].in?(%w[payout_deduction prepaid]) ? row["settlement"] : "direct"
      { "event_type" => type, "unit" => (EVENT_RATE_UNITS.include?(row["unit"]) ? row["unit"] : "per_event"),
        "amount" => amount, "direction" => direction, "settlement" => settlement }
    end.uniq { |r| r["event_type"] }
  end

  # Event types this contract prices on their own — outside the deal.
  def separately_rated_event_types
    draft_event_rates.select { |r| r["amount"].to_f.positive? }.map { |r| r["event_type"] }.uniq
  end

  # The shows the deal itself covers: every show, minus any event type with
  # its own rate. A contract without event rates is unchanged.
  def deal_shows_scope(scope)
    types = separately_rated_event_types
    types.any? ? scope.where.not(event_type: types) : scope
  end

  # Each rate as a per-event service line over this contract's live shows of
  # that type (so activation and amendments bill from what's actually booked):
  # "Rehearsal — Oct 16, 2026", folded or deducted like any service.
  #
  # A rate paid ahead in the deal's payments (ContractPaymentPlan) bills no
  # charge of its own; prepaid: true gives those lines instead, for the plan
  # to add up.
  def event_rate_service_lines(prepaid: false)
    draft_event_rates.filter_map do |rate|
      next unless rate["amount"].to_f.positive?
      next unless rate_prepaid?(rate) == prepaid

      shows = contract_shows.where(event_type: rate["event_type"], canceled: false).order(:date_and_time).to_a
      next if shows.empty?

      events = shows.map do |show|
        hours = show.duration_minutes.to_i.positive? ? (show.duration_minutes / 60.0).round(2) : 1
        event = { "starts_at" => show.date_and_time.iso8601, "hours" => hours }
        # A date with its own rate (Review the dates); $0 bills nothing. One
        # price for the whole of an hourly date is that price over its hours.
        terms = terms_for(show)
        own = terms["amount"]
        own = terms["total"].to_f / hours if terms.key?("total") && rate["unit"] == "hourly"
        own.nil? ? event : event.merge("unit_price" => own.to_f)
      end
      { "name" => EventTypes.labels[rate["event_type"]] || rate["event_type"].to_s.titleize,
        "unit" => rate["unit"] == "hourly" ? "hourly" : "flat",
        "unit_price" => rate["amount"].to_f, "direction" => rate["direction"].presence || "incoming",
        "settlement" => rate["settlement"].presence || "direct", "per_event" => true, "events" => events }
    end
  end

  # Re-bill the event rates after an amendment: pending, uncommitted charges
  # for them come off (folded ones unfold, standalone rows go), then the
  # current rates bill against the current shows. Anything paid or already
  # on a payout run is never touched (bill_services! skips what's billed), and
  # neither is a running balance — that's money still owed for an event a
  # share already part-paid.
  def reconcile_event_rate_payments!(previous_types)
    contract_payments.reset # judge "already paid" from the database, not a stale load
    names = (Array(previous_types) + separately_rated_event_types).uniq
                                                                 .map { |t| EventTypes.labels[t] || t.to_s.titleize }
    if names.any?
      contract_payments.status_pending.reject(&:in_payout_run?)
                       .select(&:includes_services?)
                       .each { |p| p.unfold_services!(names) }
      conditions = names.map { "description LIKE ?" }.join(" OR ")
      contract_payments.status_pending.where(conditions, *names.map { |n| "#{n} — %" })
                       .reject { |p| p.in_payout_run? || p.carried_balance? }.each(&:destroy!)
    end
    bill_services!(event_rate_service_lines)
  end

  # What a service line comes to: each of its dates at that date's own price
  # when it has one (a date's Edit, down to $0), otherwise quantity × price.
  def self.service_line_total(line)
    price = line["unit_price"].to_f
    events = line["per_event"] ? Array(line["events"]) : []
    return (line["quantity"].to_f * price).round(2) if events.empty?

    hourly = line["unit"] == "hourly"
    events.sum { |e| (e["unit_price"] || price).to_f * (hourly ? e["hours"].to_f : 1) }.round(2)
  end

  # "2 events · 4 hrs × $30.00/hr"; "usually" when a date has its own price.
  def self.service_line_detail(line)
    helpers = ActionController::Base.helpers
    price = helpers.number_to_currency(line["unit_price"])
    hourly = line["unit"] == "hourly"
    events = line["per_event"] ? Array(line["events"]) : []
    qty = line["quantity"].to_f
    qty_text = qty.to_i == qty ? qty.to_i.to_s : qty.to_s
    return "#{qty_text}#{hourly ? ' hr' : ''} × #{price}" if events.empty?

    count = helpers.pluralize(events.size, "event")
    if events.any? { |e| e.key?("unit_price") }
      hourly ? "#{count} · #{qty_text} hrs · usually #{price}/hr" : "#{count} · usually #{price}"
    else
      hourly ? "#{count} · #{qty_text} hrs × #{price}/hr" : "#{count} × #{price}"
    end
  end

  # Normalize the wizard/amend services form rows into draft_services line
  # hashes. One parser for both paths, so amendment can't drift (it used to
  # silently drop the settlement choice). Per-event rows carry their selected
  # dates + hours; everything else keeps the flat quantity.
  def self.normalize_service_rows(rows)
    raw = rows.respond_to?(:values) ? rows.values : Array(rows)
    raw.filter_map do |row|
      row = row.to_unsafe_h if row.respond_to?(:to_unsafe_h)
      row = row.stringify_keys
      name = row["name"].to_s.strip
      next if name.blank? || row["include"] != "1"

      line = {
        "name" => name,
        # The organization service it came from (HouseService), when there is one.
        "service_id" => row["service_id"].presence&.to_i,
        "unit" => row["unit"].presence || "flat",
        "unit_price" => row["unit_price"].to_f,
        "direction" => row["direction"].presence || "incoming",
        "settlement" => ContractPayment::SETTLEMENT_METHODS.include?(row["settlement"].to_s) ? row["settlement"].to_s : "direct"
      }

      events_raw = row["events"]
      events_raw = events_raw.values if events_raw.respond_to?(:values) && !events_raw.is_a?(Array)
      events_raw = Array(events_raw).map { |ev| (ev.respond_to?(:to_unsafe_h) ? ev.to_unsafe_h : ev).stringify_keys }
      # "And every date after it": a date unticked that way takes the service
      # off each later date too, whatever those post. Earlier dates stay.
      off_from = events_raw.filter_map { |ev| ContractServicesChange.time_key(ev["starts_at"]) if ev["include"] != "1" && ev["and_after"] == "1" }.min
      events = events_raw.filter_map do |ev|
        next unless ev["include"] == "1" && ev["starts_at"].present?
        next if off_from && ContractServicesChange.time_key(ev["starts_at"]).to_i >= off_from

        hours = ev["hours"].to_f
        hours = 1 if hours <= 0
        entry = { "starts_at" => ev["starts_at"].to_s, "hours" => hours }
        # A date priced its own way (each date's Edit), down to $0.
        own = ev["unit_price"].to_s.delete("$,").presence
        entry["unit_price"] = own.to_f.round(2) if own && own.to_f.round(2) != row["unit_price"].to_f.round(2)
        entry
      end

      # A per-event service on no dates bills nothing (it used to fall back to
      # one flat charge).
      next if row["per_event"] == "1" && events.empty?

      if row["per_event"] == "1"
        line["per_event"] = true
        line["events"] = events
        line["quantity"] = events.sum { |e| e["hours"] }.round(2)
      else
        quantity = row["quantity"].to_f
        quantity = 1 if quantity <= 0
        line["quantity"] = quantity
      end
      line.compact
    end
  end

  # Bill a set of service line items. A service they pay us for is not a second
  # invoice — it's part of the payment for the event it belongs to. So a
  # per-event service folds INTO that event's pending payment (same direction,
  # same settlement, same show/date) and the payment grows: "$350 rent" becomes
  # "$400 incl. Booth Tech $50", one pay link, one Collect. A flat (once per
  # contract) service folds into the last such payment. Only when there is no
  # payment to fold into does a service get a row of its own — and a service
  # settled by payout deduction always stays its own row (payment_schedule_groups
  # nets those against the settlement).
  #
  # Used at activation and re-billing on amendment.
  def bill_services!(services)
    shows_by_date = service_shows_by_date
    # Charges already settled — paid, or netted out of a payout run, or folded
    # into a payment that has been. Re-billing on an amendment must not raise
    # them a second time. A charge a share only partly covered counts too, by
    # its event: the covered part is paid, and its running balance ("Rehearsal
    # balance — Oct 8, 2026") is still owed — billing the event again would
    # charge the full rate on top of both.
    already_billed = contract_payments.select { |p| p.status_paid? || p.in_payout_run? || p.carried_balance? }.flat_map do |p|
      folded = p.service_components.map do |c|
        date = (Date.parse(c["billed_for"].to_s) rescue nil)
        date ? [ "#{c['name']} — #{date.strftime('%b %-d, %Y')}", date ] : [ c["name"], p.due_date ]
      end
      [ [ p.billed_description, p.due_date ] ] + folded
    end.to_set

    Array(services).each do |service|
      direction = service["direction"].presence || "incoming"
      # "Taken out of their payout" only makes sense for money they owe us on a
      # deal that pays them something; outgoing services, and any service on a
      # deal where money only comes in, are paid directly.
      settlement = service["settlement"].presence || "direct"
      settlement = "direct" unless direction == "incoming" && settlement == "payout_deduction" && can_net_services_from_payout?

      if service["per_event"] && service["events"].present?
        Array(service["events"]).each do |event|
          starts_at = (Time.zone.parse(event["starts_at"].to_s) rescue nil)
          next unless starts_at

          price = (event["unit_price"] || service["unit_price"]).to_f
          amount = service["unit"] == "hourly" ? (event["hours"].to_f * price).round(2) : price.round(2)
          next unless amount.positive?

          date = starts_at.to_date
          description = "#{service['name']} — #{starts_at.strftime('%b %-d, %Y')}"
          next if already_billed.include?([ description, date ])

          show_id = shows_by_date[date]&.first&.id
          host = service_host_payment(direction: direction, settlement: settlement, date: date, show_id: show_id)
          if host
            host.fold_service!(name: service["name"], amount: amount, billed_for: date)
          else
            contract_payments.create!(
              description: description,
              amount: amount,
              direction: direction,
              settlement_method: settlement,
              due_date: date,
              show_id: show_id
            )
          end
        end
      else
        amount = Contract.service_line_total(service)
        next unless amount.positive?

        due = contract_end_date || Date.current
        next if already_billed.include?([ service["name"], due ])

        host = service_host_payment(direction: direction, settlement: settlement, date: nil, show_id: nil)
        if host
          host.fold_service!(name: service["name"], amount: amount, billed_for: nil)
        else
          contract_payments.create!(
            description: service["name"],
            amount: amount,
            direction: direction,
            settlement_method: settlement,
            due_date: due
          )
        end
      end
    end
  end

  # The payment a service charge folds into: a pending, uncommitted, direct
  # payment of the deal itself (never another service row, never one whose
  # amount is still to be worked out from ticket sales), facing the same way.
  # Per-event: the event's own payment (by show, else by due date). Flat: the
  # last such payment on the schedule. Deduction-settled services never fold.
  def service_host_payment(direction:, settlement:, date:, show_id:)
    return nil unless settlement == "direct"

    candidates = contract_payments.status_pending.by_due_date.to_a.select do |p|
      # Never a payment of the plan: each is a set share of the dates' fees.
      p.direction == direction && p.settlement_method == "direct" && !p.amount_tbd? &&
        !p.auto_shortfall? && !p.in_payout_run? && !service_charge?(p) && !p.plan_part?
    end
    return candidates.last if date.nil?

    candidates.detect { |p| show_id && p.show_id == show_id } || candidates.detect { |p| p.due_date == date }
  end

  # This contract's shows keyed by date, for tying a per-event service payment
  # to its show. Empty (harmlessly) before activation creates them.
  def service_shows_by_date
    return {} unless production

    production.shows.group_by { |s| s.date_and_time.to_date }
  end

  # Re-bill services when a contract is amended: drop the still-pending payments
  # for the current set, record the new set, and bill it. Paid service payments
  # are never touched, so nothing that's already been settled is disturbed.
  def reconcile_service_payments!(new_services)
    old_names = draft_services.map { |s| s["name"] }.compact
    if old_names.any?
      # Services folded into a still-pending payment come back out of it first
      # (the payment shrinks back to the deal's own amount)…
      contract_payments.status_pending.reject(&:in_payout_run?)
                       .select(&:includes_services?)
                       .each { |p| p.unfold_services!(old_names) }
      # …and standalone service rows go. Per-event lines billed as
      # "Name — Oct 16, 2026", so match the bare name and its dated variants.
      conditions = old_names.map { "(description = ? OR description LIKE ?)" }.join(" OR ")
      binds = old_names.flat_map { |n| [ n, "#{n} — %" ] }
      # Pending only, and never one already committed to a payout run — that
      # money is spoken for, and destroying it would strand the run's contribution.
      contract_payments.status_pending.where(conditions, *binds)
                       .reject { |p| p.in_payout_run? || p.carried_balance? }.each(&:destroy!)
    end
    update_draft_step(:services, Array(new_services))
    bill_services!(draft_services)
  end

  # Amend: apply a freshly-edited payment list (the deal-derived payments plus any
  # by-hand extras, produced by the same Financials editor as create) to an active
  # contract.
  #
  # This reconciles by DIFF. It used to destroy every pending payment and rebuild
  # from the staged list, which had three bad consequences: it invented a second
  # payment for any date that had already been settled (a show that had happened,
  # sold tickets and been paid still got a fresh "due" row beside the paid one);
  # it could destroy a payment already committed to a payout run; and it threw
  # away every choice a manager had made by hand — settling out of the payout, a
  # hand-set amount, an already-issued pay link.
  #
  # A payment's identity is its SLOT: which way the money goes and when it's due.
  # Two payments in the same slot are the same payment as far as an amendment is
  # concerned, however the deal has re-worded or re-priced them. Slots that
  # already carry settled money are closed — nothing is ever created for them.
  def reconcile_amended_payments!(staged_payments)
    # The plan's payments (ContractPaymentPlan) are kept true by
    # settle_payment_plan!, from the dates themselves: never staged, never
    # this reconcile's to re-price or drop.
    staged = Array(staged_payments).reject { |row| row["plan_part"] }.filter_map { |row| staged_payment_attributes(row) }
    # Judge "settled" from the database: a stale load would see a charge a
    # payout run just paid as still pending, and destroy it below.
    contract_payments.reset
    # Service charges are billed by reconcile_service_payments!, never staged
    # by the Financials editor — so to this reconcile they all look like rows
    # the deal no longer produces. Leave them out entirely, or an amendment
    # that adds a service destroys its own charges moments after billing them.
    existing = contract_payments.to_a.reject { |p| service_charge?(p) || p.plan_part? }

    settled_slots = existing.select { |p| p.status_paid? || p.in_payout_run? }
                            .map { |p| payment_slot(p) }.to_set
    # Slots living inside a combined payment (merge_in!): the manager folded
    # that money into another row on purpose, and the host keeps it on top of
    # its own staged amount below — minting a fresh row for the same slot
    # would double the money. To re-price one of them, split the combined
    # payment first.
    merged_slots = existing.select(&:status_pending?).flat_map do |p|
      p.merged_components.filter_map do |c|
        date = (Date.parse(c["billed_for"].to_s) rescue nil)
        [ p.direction, date ] if date
      end
    end.to_set
    # Only pending rows that aren't committed to a run are ours to change.
    unclaimed = existing.select { |p| p.status_pending? && !p.in_payout_run? }
    kept = []

    # Two passes: an exact match first, then the same slot with different
    # wording — that's a re-priced fee, not a new payment.
    [ ->(attrs, p) { payment_slot(p) == attrs[:slot] && p.description == attrs[:description] },
      ->(attrs, p) { payment_slot(p) == attrs[:slot] } ].each do |matches|
      staged.each do |attrs|
        next if attrs[:claimed]

        match = unclaimed.detect { |p| matches.call(attrs, p) }
        next unless match

        unclaimed.delete(match)
        attrs[:claimed] = true
        # Only the deal's own fields are rewritten. settlement_method,
        # payment_token and show_id belong to the manager, and survive. A
        # settlement that turned around because its night sold under the fee
        # keeps facing the way the money went — the financials decide that,
        # not the staged row (resynced below).
        values = match.auto_shortfall? ? attrs[:values].slice(:notes) : attrs[:values]
        # A re-priced payment keeps everything folded into it — services and
        # hand-combined payments alike: the staged amount is the deal's own
        # figure, so the folded charges ride on top.
        if values.key?(:amount) && match.components_total.positive? && !values[:amount_tbd]
          values = values.merge(amount: (values[:amount].to_f + match.components_total).round(2))
        end
        match.update!(values)
        kept << match
      end
    end

    staged.each do |attrs|
      next if attrs[:claimed]
      # The guard that stops an amendment inventing money for a closed date.
      next if settled_slots.include?(attrs[:slot])
      # Money folded into a combined payment already rides on that row.
      next if merged_slots.include?(attrs[:slot])

      kept << contract_payments.create!(attrs[:values])
    end

    # Pending, uncommitted rows the amended deal no longer produces.
    unclaimed.each(&:destroy!)

    link_payments_to_shows(kept, linkable_shows.order(:date_and_time).to_a)
    resettle_from_financials!
  end

  # An amendment can change the terms a settlement is worked out from (the fee,
  # the split), so every show whose numbers are already in settles again under
  # the amended deal — the same path a financials save takes.
  def resettle_from_financials!
    return unless revenue_share? || ticket_revenue_minus_fee?

    contract_shows.includes(:show_financials, :space_rental, :production)
                  .select { |s| s.show_financials&.has_data? }
                  .each { |s| ContractPaymentSyncService.new(s).call }
  end

  # The payment schedule with deduction-settled charges folded into the
  # settlement that nets them out.
  #
  # A weekly ticket-revenue deal with a booth tech billed per show produced six
  # separate "$50, they pay us" rows beside two weekly settlements — six things
  # that look like invoices to chase, when they're actually one deduction
  # against each week's payment. Each charge attaches to the first settlement
  # due on or after it; a charge with no settlement to hide behind stays a row
  # of its own.
  #
  # Returns [{ payment:, deductions: [ContractPayment], deduction_total: Float }]
  def payment_schedule_groups(payments = nil)
    rows = payments || contract_payments.by_due_date.to_a
    # A charge settled by payout deduction never has money of its own — no
    # standalone "Paid" row, ever. It stays folded into the settlement it
    # netted (or will net) against.
    deductible, rest = rows.partition do |p|
      p.direction_incoming? &&
        ((p.status_pending? && p.deduct_from_payout?) ||
         (p.status_paid? && p.payment_method == "payout_deduction"))
    end
    settlements = rest.select { |p| p.direction_outgoing? }.sort_by(&:due_date)
    # A settlement already in a payout run has had its deductions worked out:
    # the run netted what was due by then and its amount is fixed. A charge
    # added afterwards (an amendment's new rehearsal) can't ride it.
    open_settlements = settlements.select { |s| s.status_pending? && !s.in_payout_run? }
    # A week still being played whose sales so far sit under our fee faces us
    # for now (a shortfall), and is still the week's one settlement: its
    # booth tech rides it, never a row to collect on its own (Tim, 2026-11-13).
    open_settlements = (open_settlements + rest.select { |p| shortfall_in_progress?(p) }).sort_by(&:due_date)
    # The run each settlement went out on: a paid one by its contribution, a
    # wash (settled by offset, so it left the run) by the run its reference
    # names, "offset against services (run #29)".
    run_hosts = settlements.each_with_object({}) do |s, h|
      batch_id = s.payout_contribution&.payout_batch_id ||
                 (s.payment_method == "offset" && s.reference_number.to_s[/\(run #(\d+)\)/, 1]&.to_i)
      h[batch_id] ||= s if batch_id
    end
    by_id = settlements.index_by(&:id)

    attached = Hash.new { |h, k| h[k] = [] }
    # Shares settled together with a host by one offset (before runs had
    # numbers, a wash named its shares: "offset against shares #459, #460,
    # #461"). The charges ride the last of them; the others are listed with it.
    co_shares = Hash.new { |h, k| h[k] = [] }
    orphans = []
    deductible.each do |charge|
      host =
        if charge.status_paid?
          # It belongs to the settlement it rode out on: the run its reference
          # names, or the shares it names, else by date. Never simply the
          # first share after it: that piled every charge of a run onto one
          # $14 share, "We paid them −$202.00" (contract 92, 2026-11-22).
          batch_id = charge.reference_number.to_s[/\A(?:payout|offset)_run_(\d+)\z/, 1]&.to_i
          named = charge.reference_number.to_s[/\Aoffset against shares (#\d+(?:, #\d+)*)\z/, 1]
                        .to_s.scan(/\d+/).filter_map { |id| by_id[id.to_i] }.sort_by(&:due_date)
          if named.any?
            co_shares[named.last.id] |= named[0...-1]
            named.last
          else
            run_hosts[batch_id] || settlements.detect { |s| s.due_date >= charge.due_date } || settlements.last
          end
        else
          # Still owed: it nets against the first open settlement due on or
          # after it (the same cutoff the run applies). None ahead means it
          # stands alone until a later share or a pay link settles it.
          open_settlements.detect { |s| s.due_date >= charge.due_date }
        end
      host ? attached[host.id] << charge : orphans << charge
    end

    (rest + orphans).sort_by(&:due_date).map do |payment|
      charges = attached[payment.id].sort_by(&:due_date)
      { payment: payment, deductions: charges, deduction_total: charges.sum { |c| c.amount.to_f },
        co_shares: co_shares.fetch(payment.id, []) }
    end
  end

  # A settlement whose stretch of shows isn't finished: a night still to come,
  # or (for an organization that settles up) a day of it not settled yet.
  # Until then its amount is "so far": sales can still land, and nothing is
  # paid or collected (Tim, 2026-11-13).
  def settlement_in_progress?(payment)
    return false unless payment.status_pending? && !payment.in_payout_run?
    return false unless (revenue_share? || ticket_revenue_minus_fee?) && settlement_payment?(payment)

    shows = settlement_shows_for(payment).select(&:date_and_time)
    return false if shows.empty?

    shows.map(&:date_and_time).max > Time.current || SettleUp.awaiting_settlement(organization, shows).any?
  end

  # The same settlement while it faces us: sales so far are under our fee.
  def shortfall_in_progress?(payment)
    payment.direction_incoming? && payment.auto_shortfall? && settlement_in_progress?(payment)
  end

  # Does a charge they owe have a week in progress to ride, though that week
  # faces us for now? (ContractPayment#deduct_from_payout?)
  def shortfall_in_progress_for?(charge)
    contract_payments.any? { |p| p.id != charge.id && p.due_date && charge.due_date && p.due_date >= charge.due_date && shortfall_in_progress?(p) }
  end

  # --- Versions ---------------------------------------------------------------
  # A version is the document at a moment. It is history, not a restore point:
  # shows, rentals, payments and payouts are live shared records and are never
  # rolled back by looking at an old version.

  def current_version
    contract_versions.ordered.last
  end

  def latest_executed_version
    contract_versions.where.not(executed_at: nil).ordered.last
  end

  # Capture the pre-amendment state as v1 for a contract that was never signed
  # through CocoScout — otherwise its first amendment would be labelled "v1",
  # which reads as a lie about what came before.
  def ensure_baseline_version!(created_by: nil)
    return current_version if contract_versions.any?

    cut_version!(requires_signature: false, created_by: created_by,
                 change_summary: "Baseline — the contract as it stood before this amendment")
  end

  def cut_version!(requires_signature:, created_by: nil, change_summary: nil, amendment_data: {})
    with_lock do
      next_number = (contract_versions.maximum(:version_number) || 0) + 1
      contract_versions.create!(
        version_number: next_number,
        content_snapshot: render_signable_document.to_s,
        deal_snapshot: version_deal_snapshot,
        contract_template: contract_template,
        template_version: contract_template&.version,
        requires_signature: requires_signature,
        change_summary: change_summary,
        # A correction nobody has to sign takes effect the moment it's applied.
        executed_at: requires_signature ? nil : Time.current,
        created_by: created_by
      )
    end
  end

  # Re-render a version that hasn't been signed or sent yet, rather than cutting
  # another one — repeated edits before sending shouldn't inflate the number.
  #
  # A version holding a staged amendment is rendered with the amendment in
  # it. Rendered from the live contract, the document lost every change the
  # amendment made (its new dates, its new deal), and that is what both
  # parties then signed (Tim, 2026-11-30).
  def refresh_version!(version)
    document, snapshot = if version.staged_amendment.present?
      preview_amendment(version.staged_amendment, force_overlap: version.force_overlap?)
    else
      [ render_signable_document.to_s, version_deal_snapshot ]
    end
    version.update!(content_snapshot: document,
                    deal_snapshot: snapshot,
                    contract_template: contract_template,
                    template_version: contract_template&.version)
    version
  end

  def version_deal_snapshot
    {
      "draft_data" => draft_data.except("amend", "services_change", ContractDateRemovalImpact::FOLLOW_UP_KEY),
      "appendixes" => contract_appendixes.ordered.map { |a| { "title" => a.title, "position" => a.position, "body_html" => a.body_html } }
    }
  end

  # --- Applying an amendment ---------------------------------------------------
  # Extracted from the controller so it can run twice: once inside a rolled-back
  # transaction to render the document the counterparty is being asked to sign,
  # and once for real when they sign it.
  #
  # Every side effect on Show and SpaceRental is after_commit, so the preview
  # pass leaves nothing behind — no calendar syncs, no sign-up form instances,
  # no contract-payment syncs.
  def apply_amendment!(amend = amend_data, force_overlap: false)
    new_bookings = amend["new_bookings"] || []
    # This contract's own nights only: the ids come from the amend form, and
    # the shows below are found by rental id, so a foreign id took another
    # contract's show (any organization's) with it.
    removed_rental_ids = space_rentals.where(id: Array(amend["removed_rental_ids"])).pluck(:id)
    staged_name = amend["production_name"].to_s.strip

    # The deal config first, so payments derive the right direction.
    previous_rated_types = separately_rated_event_types
    update_draft_step(:payment_structure, amend["payment_structure"]) if amend.key?("payment_structure")
    update_draft_step(:payment_config, amend["payment_config"]) if amend.key?("payment_config")
    update_draft_step(:ticketing, amend["ticketing"]) if amend.key?("ticketing")
    update!(offers_mailing_list: amend["offers_mailing_list"]) if amend.key?("offers_mailing_list")
    if amend.key?("services")
      # The shifts the manager agreed come off with the services they were
      # for (ContractServiceStaffImpact), read before the services change.
      staff = if Array(amend["unschedule_shift_ids"]).any?
        ContractServiceStaffImpact.new(self, amend["services"], skip_rental_ids: removed_rental_ids + (amend["moved_rentals"] || {}).keys)
      end
      reconcile_service_payments!(amend["services"])
      staff&.unschedule!(only: amend["unschedule_shift_ids"])
    end

    if staged_name.present? && staged_name != production_name.to_s
      update!(production_name: staged_name)
      production&.update!(name: staged_name)
    end

    # Each date's own terms (Change the deal → Review the dates), on the
    # nights as they stand before any move, so a moved night keeps its own.
    existing_rental_ids = space_rentals.pluck(:id)
    stamp_amended_date_terms!(amend["date_terms"], space_rentals.to_a) if amend.key?("date_terms")

    # A night only changing time moves in place ("Change time" on the bookings
    # step), so its show keeps its ticket buyers, cast, staffing and payments.
    # Removing it and adding another would throw all of that away.
    (amend["moved_rentals"] || {}).each do |rental_id, staged|
      next if removed_rental_ids.map(&:to_i).include?(rental_id.to_i)

      rental = space_rentals.find_by(id: rental_id)
      times = rental && ContractDateChanges.staged_times(rental, staged)
      ContractDateChanges.retime!(contract: self, rental: rental, **times) if times
    end

    if removed_rental_ids.any?
      removed_show_ids = Show.where(space_rental_id: removed_rental_ids).pluck(:id)
      # A night that sold tickets can't just vanish with its buyers' orders:
      # cancel it in Shows & Events instead, where the buyers are refunded.
      # Abandoned checkouts and comps given back don't count (they go with it).
      sold = TicketListing.where(show_id: removed_show_ids).count(&:worth_keeping?)
      raise TicketsSoldError, "Tickets were sold for #{sold == 1 ? 'one of the nights' : "#{sold} of the nights"} being removed. " \
                              "To change a time, use Change time on the night instead, so its buyers keep their tickets. " \
                              "To drop #{sold == 1 ? 'it' : 'them'}, cancel #{sold == 1 ? 'it' : 'them'} in Shows & Events first, so the buyers are refunded." if sold.positive?

      # Unlink referencing payments first — contract_payments.show_id has a FK
      # that blocks deleting a referenced show — and suppress the per-show
      # payment sync, which re-links a payment to the show being deleted
      # (same treatment as cancel! and ContractDateChanges).
      ContractPayment.where(show_id: removed_show_ids).update_all(show_id: nil) if removed_show_ids.any?
      # destroy!, never destroy_all: a show that won't go must stop the
      # amendment. destroy_all returned false quietly, the booking went
      # anyway, and the show lived on, cut loose from its contract.
      Show.without_contract_payment_sync { Show.where(id: removed_show_ids).find_each(&:destroy!) }
      space_rentals.where(id: removed_rental_ids).find_each(&:destroy!)
    end

    # The contract's own event type is the fallback; a booking added by this
    # amendment can name its own (a rehearsal alongside the shows).
    new_bookings.each { |booking| create_amended_booking!(booking, default_event_type, force_overlap) }
    # The nights this amendment added take their terms too.
    if amend.key?("date_terms")
      stamp_amended_date_terms!(amend["date_terms"], space_rentals.reload.where.not(id: existing_rental_ids).to_a)
    end

    # After shows exist, so per-event payments can link to them; each date at
    # its own fee on a per-event deal.
    reconcile_amended_payments!(apply_show_terms_to_payments(amend["payments"])) if amend.key?("payments")
    # A whole-run minimum's top-up follows the amended dates and deal.
    @preloaded_money_shows = nil
    settle_run_guarantee!

    # Rates for non-ticketed nights bill from the shows as they now stand.
    if previous_rated_types.any? || separately_rated_event_types.any?
      reconcile_event_rate_payments!(previous_rated_types)
    end
    # A deal paid in a few payments splits what the dates now come to.
    settle_payment_plan!

    # The term is exactly what's booked now — dropping the last night of a run
    # shortens it, not just adding one lengthens it.
    rentals = space_rentals.reload
    if rentals.any?
      update!(
        contract_start_date: rentals.minimum(:starts_at).to_date,
        contract_end_date: rentals.maximum(:ends_at).to_date
      )
    end

    # The production's ticketing follows the amended prices, seats, codes and nights.
    TicketListingSync.for_contract(self)
    true
  end

  # What the amended contract WOULD look like, without leaving a trace. Applied
  # inside a savepoint and rolled back, so the document we send for signature
  # describes the proposed deal while the live records still describe the
  # current one.
  def preview_amendment(amend = amend_data, force_overlap: false, template: contract_template)
    document = nil
    snapshot = nil
    transaction(requires_new: true) do
      apply_amendment!(amend, force_overlap: force_overlap)
      document = render_document_for(template).to_s
      snapshot = version_deal_snapshot
      raise ActiveRecord::Rollback
    end
    reload
    [ document, snapshot ]
  end

  # An amendment is staged and waiting on a signature. Nothing about it has
  # touched the live contract yet.
  def amendment_pending?
    v = current_version
    v.present? && v.requires_signature? && v.executed_at.nil? && v.staged_amendment.present?
  end

  # The document the Prepare and Sign steps show: with an amendment waiting
  # on signature, the contract as the amendment leaves it; otherwise the
  # contract as it stands.
  def document_to_sign(template: contract_template)
    return render_document_for(template) unless amendment_pending?

    version = current_version
    preview_amendment(version.staged_amendment, force_overlap: version.force_overlap?, template: template).first.html_safe
  end

  # Throws away an amendment staged for signature (Tim, 2026-10-18: Cancel
  # on its send step said "draft discarded" and discarded nothing). The
  # version holding it goes, with any signature made on it, the staged
  # changes go, and the contract's signing state goes back to executed:
  # the deal in force is the one that was signed.
  def discard_pending_amendment!
    transaction { reopen_pending_amendment! && clear_amend_data }.present?
  end

  # The same, keeping the staged changes: the version and its signature go,
  # the contract reads as signed again, and the changes wait on the
  # amendment's review page to be looked over and staged again (Tim,
  # 2026-10-18: "unsign it, tweak something, sign it again").
  def reopen_pending_amendment!
    return false unless amendment_pending?

    transaction do
      current_version.destroy!
      update!(signing_state: latest_executed_version ? :executed : :unsent)
    end
    true
  end

  # Takes the organization's signature back off a version that hasn't gone
  # out yet, to change something and sign again. The version stays and is
  # re-rendered at the next signing (ContractVersion#refreshable?).
  def unsign!
    return false unless signing_awaiting_send?

    transaction do
      current_version&.contract_signatures&.role_organization&.destroy_all
      update!(signing_state: :unsent)
    end
    true
  end

  def create_amended_booking!(booking, default_event_type, force_overlap)
    starts_at = Time.zone.parse(booking["starts_at"])
    ends_at = starts_at + (booking["duration"] || 2).to_f.hours

    rental = space_rentals.create!(
      location_id: booking["location_id"],
      location_space_id: booking["space_id"].presence,
      starts_at: starts_at,
      ends_at: ends_at,
      event_starts_at: booking["event_starts_at"].present? ? Time.zone.parse(booking["event_starts_at"]) : nil,
      event_ends_at: booking["event_ends_at"].present? ? Time.zone.parse(booking["event_ends_at"]) : nil,
      notes: booking["notes"],
      confirmed: true,
      allow_overlap: force_overlap
    )

    return unless production

    production.shows.create!(
      date_and_time: rental.effective_event_starts_at,
      duration_minutes: rental.effective_duration_minutes,
      location: rental.location,
      location_space: rental.location_space,
      space_rental: rental,
      event_type: booking["event_type"].presence || default_event_type
    )
  end

  # Re-derive the contract's span from the dates it actually holds. Called after
  # dates are added, removed or moved.
  def refresh_dates_from_rentals!
    starts = space_rentals.minimum(:starts_at)
    ends = space_rentals.maximum(:ends_at)
    return if starts.nil? || ends.nil?

    update!(contract_start_date: starts.to_date, contract_end_date: ends.to_date)
  end

  # Which way the money goes and when it's due — see reconcile_amended_payments!.
  # A settlement that turned around (its night sold under the fee, so it faces
  # us instead of them) still occupies the slot the deal generates for that
  # date — otherwise an amendment would see that slot as empty and invent a
  # second settlement beside it.
  def payment_slot(payment)
    direction = payment.auto_shortfall? ? settlement_direction : payment.direction
    [ direction, payment.due_date ]
  end

  # A payment billed from the services list: named for the service, bare or
  # with its event date ("Booth Tech" / "Booth Tech — Aug 9, 2026") — the same
  # shapes bill_services! writes and reconcile_service_payments! matches. A
  # running balance carried from a partly covered charge (an event rate's or a
  # service's) is one too: never a settlement, never the deal's to re-stage.
  def service_charge?(payment)
    return true if payment.carried_balance?

    draft_services.any? do |s|
      name = s["name"].to_s
      name.present? && (payment.description == name || payment.description.to_s.start_with?("#{name} — "))
    end
  end

  def staged_payment_attributes(row)
    tbd = row["amount_tbd"] == true || row["amount_tbd"] == "true"
    amount = row["amount"].to_f
    return nil if amount <= 0 && !tbd

    direction = row["direction"].presence || settlement_direction
    due_date = row["due_date"].present? ? Date.parse(row["due_date"].to_s) : (contract_end_date || Date.current)

    {
      slot: [ direction, due_date ],
      description: row["description"],
      claimed: false,
      values: {
        description: row["description"],
        amount: amount,
        amount_tbd: tbd,
        direction: direction,
        due_date: due_date,
        notes: row["notes"]
      }
    }
  end

  def update_draft_step(step_name, data)
    self.draft_data = draft_data.merge(step_name.to_s => data)
    save!
  end

  # Amend data helpers (for amending existing active contracts)
  def amend_data
    draft_data["amend"] || {}
  end

  def update_amend_data(data)
    self.draft_data = draft_data.merge("amend" => data)
    save!
  end

  def clear_amend_data
    new_data = draft_data.except("amend")
    self.draft_data = new_data
    save!
  end

  # Validation for activation
  def valid_for_activation?
    errors.clear

    errors.add(:base, "Must have at least one booking") if draft_bookings.empty? && space_rentals.empty?
    errors.add(:base, "Contract start date is required") if contract_start_date.blank?
    errors.add(:base, "Contract end date is required") if contract_end_date.blank?

    errors.empty?
  end

  # How this contract's money maps into the org's Money totals, so contract money
  # isn't siloed — it flows into revenue and payout totals like everything else.
  #
  # Gross model: when WE sell the tickets, the full ticket revenue is money coming
  # in and the contractor's share is a payout going out (profit = our cut). When
  # THEY sell, we only ever see our cut (money in, nothing out). Flat deals fall
  # back to the contract's own payments by direction.
  #
  # Returns { money_in:, money_out: } in dollars.
  # range: only the money that belongs to that period (the Money hub's This
  # month, Last quarter...): shows dated in it, and for flat deals payments
  # for a date in it that has come (payments_amount_sum). nil is the whole
  # contract.
  def money_summary(range = nil)
    if revenue_share? || ticket_revenue_minus_fee?
      # The ticket settlement is counted from the shows; everything else the
      # deal charges (a rehearsal night at its own rate, Booth Tech, a
      # deposit, an extra added by hand) is counted from its payments.
      settled = settlement_money(range)
      { money_in: (settled[:money_in] + other_payments_amount_sum("incoming", range)).round(2),
        money_out: (settled[:money_out] + other_payments_amount_sum("outgoing", range)).round(2) }
    else
      # Flat deals: the contract's own payments are the money, by direction.
      {
        money_in: payments_amount_sum("incoming", range),
        money_out: payments_amount_sum("outgoing", range)
      }
    end
  end

  # The ticket settlement's money for the period: what the shows made and
  # what the deal hands back or keeps.
  def settlement_money(range)
    if revenue_share?
      summary = range ? build_revenue_share_summary(money_shows_in(range)) : revenue_share_summary
      return { money_in: 0.0, money_out: 0.0 } unless summary

      if who_sells_tickets == "org"
        { money_in: summary[:confirmed_revenue], money_out: summary[:contractor_share] }
      else
        { money_in: summary[:our_share], money_out: 0.0 }
      end
    else
      summary = range ? build_flat_fee_revenue_summary(money_shows_in(range)) : flat_fee_revenue_summary
      return { money_in: 0.0, money_out: 0.0 } unless summary

      # We sell, keep a fee, hand back the rest: full revenue in, their remainder
      # out. A night that sold under the fee leaves them owing us the shortfall,
      # which reaches us as its own payment — so it's money in as well.
      { money_in: summary[:confirmed_revenue] + summary[:shortfall].to_f,
        money_out: summary[:contractor_share] }
    end
  end

  # A payment that is (or will be) the ticket settlement for a night, a week
  # or the run: the TBD or share-named ones, and any tied to one of the deal's
  # shows that isn't a service charge or a deduction (the same rule
  # find_payment_for_show answers by). Everything else is charged on its own.
  def settlement_payment?(payment)
    return false if run_guarantee_payment?(payment)
    return true if payment.amount_tbd? || payment.auto_shortfall?
    return true if payment.description.to_s.start_with?("Ticket revenue") || payment.description.to_s.match?(/revenue share/i)
    return false if payment.show_id.blank? || payment.settlement_method == "payout_deduction" || service_charge?(payment)

    !separately_rated_event_types.include?(payment.show&.event_type)
  end

  # Sum of this contract's payments in one direction, using the in-memory
  # records when the association is already (pre)loaded.
  # Cancelled payments are history, not money — they never count.
  def payments_amount_sum(direction, range = nil)
    sum_payments(live_payments, direction, range)
  end

  # The same, for the payments that aren't the ticket settlement.
  def other_payments_amount_sum(direction, range = nil)
    sum_payments(live_payments.reject { |p| settlement_payment?(p) }, direction, range)
  end

  def live_payments
    payments = contract_payments.loaded? ? contract_payments.to_a : contract_payments.where.not(status: "cancelled").includes(:show).to_a
    payments.reject(&:status_cancelled?)
  end

  def sum_payments(payments, direction, range)
    payments = payments.select { |p| p.direction == direction }
    # A period counts a payment on the date it's for (its due date: "Rehearsal
    # — Oct 7" is due Oct 7), the way Books counts money when earned, and
    # only once that date has come or it's paid: like a show, money for a date
    # still ahead isn't this period's yet (Tim, 2026-11-02).
    if range
      payments = payments.select do |p|
        day = p.due_date || p.paid_date
        day && range.cover?(day.in_time_zone) && (p.status_paid? || day <= Date.current)
      end
    end
    payments.sum { |p| p.amount.to_f }
  end

  # What this contract has made us vs cost us, for display. A revenue-share
  # deal where WE sell isn't "-$155" — it made us the ticket revenue on its
  # shows and cost us the contractor's share; a rental made us the rent. Wraps
  # money_summary (which already knows this per contract type) and flags shows
  # whose financials aren't in yet, so a low "made" reads as "so far".
  #
  # Returns { made:, cost:, net:, pending_shows: } in dollars.
  def money_display
    summary = money_summary
    pending =
      if revenue_share?
        revenue_share_summary&.dig(:pending_count).to_i
      elsif ticket_revenue_minus_fee?
        flat_fee_revenue_summary&.dig(:pending_count).to_i
      else
        0
      end

    made = summary[:money_in].to_f
    cost = summary[:money_out].to_f
    { made: made, cost: cost, net: made - cost, pending_shows: pending }
  end

  # What one night on this contract made us, all in — the number a manager
  # wants for "how did Friday do?": the tickets we sold (when we sell), less
  # what we handed the contractor, plus what they paid us. Payments linked to
  # the show carry the settlement (services folded in and all); a deal that
  # settles by the week, month or run has no per-show payment, so its night
  # reads from the terms instead. nil when there's nothing to say — a deal
  # with no tickets and no payment on this night.
  #
  # Returns { show:, net:, pending:, late:, lines: [ [label, signed amount] ],
  # payments: [the linked payments], settled_together: } — net is nil while
  # the numbers aren't in yet (pending).
  def night_result(show)
    financials = show.show_financials
    revenue = financials&.has_data? ? financials.total_revenue.to_f : nil
    payments = live_contract_payments.select { |p| p.show_id == show.id }
    sells = org_sells_tickets?
    return nil if !sells && !revenue_share? && payments.empty?

    counterparty = (contractor_name.presence || production_name.presence || production&.name).to_s
    lines = []
    lines << [ sells ? "Ticket sales" : "#{counterparty} ticket sales", revenue ] if revenue && (sells || revenue_share?)

    net =
      if payments.any?
        payments.each do |p|
          next if p.amount_tbd? && p.amount.to_f.zero?

          lines << (p.direction_incoming? ? [ "#{counterparty} paid us", p.amount.to_f ] : [ "Paid #{counterparty}", -p.amount.to_f ])
        end
        (sells ? revenue.to_f : 0.0) + payments.select(&:direction_incoming?).sum { |p| p.amount.to_f } -
          payments.reject(&:direction_incoming?).sum { |p| p.amount.to_f }
      elsif revenue.nil?
        nil
      elsif revenue_share?
        # The night's settled share, so a per-show minimum counts here too.
        settled = settled_share_amount([ show ])
        raw_theirs = (revenue * their_share_for(show) / 100.0).round(2)
        ours = if sells then (revenue - settled).round(2)
        elsif draft_payment_config["who_sells_tickets"] == "contractor" then settled
        else (revenue * our_share_for(show) / 100.0).round(2)
        end
        if sells
          words = guarantee_per_show? && settled > raw_theirs ? "#{counterparty}'s minimum guarantee" : "#{counterparty}'s #{number_for(their_share_for(show))}% share"
          lines << [ words, -settled ]
        else
          lines << [ "Your #{number_for(our_share_for(show))}% share", ours ]
        end
        ours
      elsif ticket_revenue_minus_fee?
        fee = flat_fee_for_shows([ show ])
        remainder = (revenue - fee).round(2)
        if remainder.positive?
          lines << [ "Handed back to #{counterparty}", -remainder ]
        elsif remainder.negative?
          lines << [ "#{counterparty} owes the shortfall", -remainder ]
        end
        fee
      else
        revenue # we sell and keep it all
      end

    pending = revenue.nil? && (sells || revenue_share?)
    {
      show: show,
      net: pending ? nil : net.to_f.round(2),
      pending: pending,
      # A settlement that's still TBD isn't late — the numbers just aren't in.
      late: payments.any? { |p| p.late? && !(p.amount_tbd? && p.amount.to_f.zero?) },
      lines: lines,
      payments: payments,
      settled_together: payments.empty? && (revenue_share? || ticket_revenue_minus_fee?) && !%w[per_event next_day same_day].include?(settlement_cadence)
    }
  end

  # This contract's payments that still count (cancelled rows are history),
  # from memory when the association is already loaded.
  def live_contract_payments
    contract_payments.to_a.reject(&:status_cancelled?)
  end

  def number_for(value)
    f = value.to_f
    f == f.to_i ? f.to_i : f
  end
  private :number_for

  # Financial summary
  def total_incoming
    contract_payments.where(direction: "incoming", status: "paid").sum(:amount)
  end

  def total_outgoing
    contract_payments.where(direction: "outgoing").where.not(status: "cancelled").sum(:amount)
  end

  def net_amount
    total_incoming - total_outgoing
  end

  def pending_payments
    contract_payments.where(status: "pending")
  end

  # Past due by ContractPayment#overdue?, which leaves out a charge still
  # waiting on their next share. A relation, so callers can sum and count it.
  def overdue_payments
    late_ids = contract_payments.where(status: "pending").where("due_date < ?", Date.current).select(&:overdue?).map(&:id)
    contract_payments.where(id: late_ids)
  end

  # Shows covered by THIS contract. When the production is shared by several
  # contracts, each contract only "owns" the shows booked through its own space
  # rentals. When the production belongs to only this contract, all of its shows
  # are this contract's (covers any show created without an explicit rental).
  def contract_shows
    rental_show_ids = Show.where(space_rental_id: space_rentals.select(:id)).select(:id)

    if production_id.present? && production && production.contracts.size <= 1
      Show.where(production_id: production_id).or(Show.where(id: rental_show_ids))
    else
      Show.where(id: rental_show_ids)
    end
  end

  # The shows a payment may be LINKED to.
  #
  # contract_shows deliberately widens to every show in the production when the
  # production has a single contract, so that shows created without an explicit
  # rental still count. On a production that comes back year after year that
  # also sweeps in earlier runs, and the positional fallbacks in
  # #link_payments_to_shows, #shows_for_payment and #find_payment_for_show will
  # pair this run's payments with those older nights — the payment then
  # reports, settles from, and survives the deletion of the wrong date.
  #
  # Once this contract has booked a room, its nights ARE its rentals' shows, so
  # that is the whole answer and the production-wide widening is not needed.
  # Only a contract with no rentals of its own falls back to it. Deliberately
  # not filtered by contract_start_date/contract_end_date: those track the
  # rental span, so a contract whose shows aren't rental-backed can hold shows
  # legitimately outside them.
  def linkable_shows
    return contract_shows unless space_rentals.exists?

    Show.where(space_rental_id: space_rentals.select(:id))
  end

  # The not-canceled shows (with financials) that money summaries read from.
  # Batch callers set this via Contract.preload_money_data so a page of
  # contracts doesn't re-query shows per row.
  attr_writer :preloaded_money_shows

  def money_shows
    @preloaded_money_shows ||= deal_shows_scope(contract_shows.where(canceled: false)).includes(show_financials: :expense_items).to_a
  end

  def money_shows_in(range)
    money_shows.select { |show| range.cover?(show.date_and_time) }
  end

  # Preload everything money_summary/money_display need for a list of contracts
  # in a fixed number of queries: payments, rentals, sibling-contract counts,
  # and each contract's owned shows with financials.
  def self.preload_money_data(contracts)
    contracts = Array(contracts)
    return contracts if contracts.empty?

    ActiveRecord::Associations::Preloader.new(
      records: contracts,
      associations: [ { contract_payments: [ :show, { payout_contribution: :payout_batch } ] },
                      :space_rentals, { production: :contracts } ]
    ).call

    rental_owner = {}
    contracts.each { |c| c.space_rentals.each { |r| rental_owner[r.id] = c } }

    # Mirrors #contract_shows: a production's shows belong to its contract only
    # when that contract is the production's sole contract.
    sole_owner = contracts.select { |c| c.production_id.present? && c.production && c.production.contracts.size <= 1 }
                          .index_by(&:production_id)

    shows_by_contract = Hash.new { |h, k| h[k] = [] }
    if rental_owner.any? || sole_owner.any?
      Show.where(canceled: false)
          .merge(Show.where(production_id: sole_owner.keys).or(Show.where(space_rental_id: rental_owner.keys)))
          .includes(show_financials: :expense_items)
          .each do |show|
            owners = [ rental_owner[show.space_rental_id], sole_owner[show.production_id] ].compact.uniq
            owners.each { |owner| shows_by_contract[owner.id] << show }
          end
    end

    contracts.each do |c|
      rated = c.separately_rated_event_types
      c.preloaded_money_shows = shows_by_contract[c.id].reject { |show| rated.include?(show.event_type) }
    end
    contracts
  end

  # Revenue share financial helpers — calculates from show-level financials
  def contractor_share_percentage
    return nil unless revenue_share?
    100.0 - revenue_share_percentage
  end

  # Returns { confirmed_revenue: X, tbd_count: N, contractor_share: Y }
  def revenue_share_summary
    return @revenue_share_summary if defined?(@revenue_share_summary)

    @revenue_share_summary = build_revenue_share_summary(money_shows)
  end

  def build_revenue_share_summary(all_shows)
    return nil unless revenue_share?

    confirmed_shows = all_shows.select { |s| s.show_financials&.has_data? }
    pending_shows = all_shows - confirmed_shows

    confirmed_revenue = confirmed_shows.sum { |s| settled_revenue(s.show_financials) }
    # Rounded the way the money is paid: once per settlement (a night, a week,
    # the run), with the other side as the remainder, so Financials never sits
    # a cent off the payments (a 50% share of $161.25 is paid as $80.63;
    # 2026-11-02). A date can have its own share (Review the dates).
    settled = settlement_show_groups(confirmed_shows).sum { |group| settled_share_amount(group) }.round(2)
    if draft_payment_config["who_sells_tickets"] == "contractor"
      our_share_amount = settled
      contractor_share_amount = (confirmed_revenue - settled).round(2)
    else
      contractor_share_amount = settled
      our_share_amount = (confirmed_revenue - settled).round(2)
    end
    # A whole-run minimum's top-up, once worked out, is theirs and out of ours
    # (ContractRevenueGuarantee); a per-show one is already in each night.
    topup = run_guarantee_topup&.dig(:topup).to_f
    if topup.positive?
      contractor_share_amount = (contractor_share_amount + topup).round(2)
      our_share_amount = (our_share_amount - topup).round(2)
    end

    {
      confirmed_revenue: confirmed_revenue,
      confirmed_count: confirmed_shows.count,
      pending_count: pending_shows.count,
      our_share: our_share_amount,
      contractor_share: contractor_share_amount,
      total_shows: all_shows.count,
      guarantee_extra: (guarantee_extra_for(confirmed_shows) + topup).round(2)
    }
  end

  # Returns financial summary for ticket_revenue_minus_fee contracts
  def flat_fee_revenue_summary
    return @flat_fee_revenue_summary if defined?(@flat_fee_revenue_summary)

    @flat_fee_revenue_summary = build_flat_fee_revenue_summary(money_shows)
  end

  def build_flat_fee_revenue_summary(all_shows)
    return nil unless ticket_revenue_minus_fee?

    confirmed_shows = all_shows.select { |s| s.show_financials&.has_data? }
    pending_shows = all_shows - confirmed_shows

    confirmed_revenue = confirmed_shows.sum { |s| settled_revenue(s.show_financials) }
    # The fee is charged per show, so what we've actually earned so far tracks
    # the shows whose numbers are in — it doesn't sit at the full contract fee
    # while half the run is still unreported.
    fee = flat_fee_for_shows(confirmed_shows)

    # Each settlement stands on its own, exactly as its payment does: a night
    # that sold above the fee hands back the difference, and a night that sold
    # below it leaves them owing us the shortfall. Netting the whole run in one
    # go would let a good night quietly pay off a bad one, which is neither what
    # the payments say nor what anyone agreed to.
    contractor_amount = 0.0
    shortfall_amount = 0.0
    settlement_show_groups(confirmed_shows).each do |group|
      remainder = settlement_remainder(group)
      remainder.positive? ? contractor_amount += remainder : shortfall_amount -= remainder
    end

    {
      confirmed_revenue: confirmed_revenue,
      confirmed_count: confirmed_shows.count,
      pending_count: pending_shows.count,
      our_share: fee,
      contractor_share: contractor_amount.round(2),
      # What they still owe us because their ticket revenue came in under our
      # fee. Carried as real incoming payments by ContractPaymentSyncService.
      shortfall: shortfall_amount.round(2),
      total_shows: all_shows.count
    }
  end

  # What one settlement moves, signed: positive is revenue we hand back to them,
  # negative is fee their revenue didn't cover, which they owe us.
  def settlement_remainder(shows)
    shows = Array(shows)
    return 0.0 if shows.empty?

    revenue = shows.sum { |s| settled_revenue(s.show_financials) }
    (revenue - flat_fee_for_shows(shows)).round(2)
  end

  # The shows this contract settles together, one group per settlement, oldest
  # first. A deal that settles once has a single group covering the whole run.
  def settlement_show_groups(shows = money_shows)
    shows = Array(shows).select(&:date_and_time).sort_by(&:date_and_time)
    return shows.any? ? [ shows ] : [] unless settles_periodically?

    # Grouping an already date-sorted list keeps the groups in date order too.
    case settlement_cadence
    when "weekly"
      shows.group_by { |s| s.date_and_time.to_date.beginning_of_week(SETTLEMENT_WEEK_STARTS_ON) }.values
    when "monthly"
      shows.group_by { |s| s.date_and_time.to_date.beginning_of_month }.values
    else # per_event, next_day, same_day — every show settles on its own
      shows.map { |s| [ s ] }
    end
  end

  # A settlement for a stretch of shows (a week, a month, the whole run) rather
  # than one night. It belongs to no single show, so a show link on it is never
  # the answer to "which shows does this cover": a week's settlement tied to
  # its first night counted one night's fee and one night's ticket sales
  # (contract 107, 2026-11-08: "Our fee −$70.00" on a $250 a show deal).
  PER_NIGHT_CADENCES = %w[per_event next_day same_day].freeze

  def period_settlement?(payment)
    return false unless revenue_share? || ticket_revenue_minus_fee?
    return false if PER_NIGHT_CADENCES.include?(settlement_cadence)

    payment.amount_tbd? || payment.auto_shortfall? ||
      payment.description.to_s.start_with?("Ticket revenue") || payment.description.to_s.match?(/revenue share/i)
  end

  # Our fee night by night, as [show, fee] pairs, for a settlement that lists
  # its working a day at a time (Tim, 2026-11-08: "tickets for this day, our
  # fee for this day, booth tech for this day"). Nil when the nights' fees
  # don't add up to `total` (a whole-run fee that rounds), or when there are
  # too many nights to list; the caller then shows one line for the fee.
  FEE_LINES_LIMIT = 7

  def fee_by_night(shows, total: nil)
    shows = Array(shows).select(&:date_and_time).sort_by(&:date_and_time)
    return nil unless ticket_revenue_minus_fee? && shows.size.between?(1, FEE_LINES_LIMIT)

    lines = shows.map { |show| [ show, fee_for_show(show).round(2) ] }
    total ||= flat_fee_for_shows(shows)
    (lines.sum(&:last) - total.to_f).abs < 0.005 ? lines : nil
  end

  # What a minus-fee settlement is called while it faces them: the fee for
  # every show it covers and the stretch it's for, the way the contract first
  # wrote it ("Ticket revenue less $750.00 fee — week of Nov 2"). The sync used
  # to rename a week for one show's fee and the nights whose sales were in so
  # far ("less $250.00 fee — Nov 5–Nov 6").
  def minus_fee_settlement_name(payment, shows = nil)
    covered = settlement_shows_for(payment)
    fee = covered.any? ? flat_fee_for_shows(covered) : flat_fee_per_show
    label =
      case settlement_cadence
      when "once" then nil
      when "weekly" then "week of #{payment.due_date.beginning_of_week(SETTLEMENT_WEEK_STARTS_ON).strftime('%b %-d')}"
      when "monthly" then payment.due_date.strftime("%B %Y")
      else
        night = Array(shows).filter_map(&:date_and_time).min || covered.filter_map(&:date_and_time).min || payment.due_date
        night.strftime("%b %-d")
      end
    base = "Ticket revenue less #{deal_money(fee)} fee"
    label ? "#{base} — #{label}" : base
  end

  # The fee due across a given number of shows. A per-show deal is simply the
  # price times the count; a whole-contract total is allocated proportionally,
  # and lands on exactly flat_fee_amount once every show is counted so a run
  # never over- or under-charges by a rounding cent.
  # The shows one settlement covers — the same grouping
  # ContractPaymentSyncService settles by: a per-event settlement covers its own
  # night, a deal that settles once covers every show, a weekly/monthly one
  # covers the shows in its period.
  def settlement_shows_for(payment)
    if payment.show_id.present? && !period_settlement?(payment)
      return money_shows.select { |s| s.id == payment.show_id }
    end

    case settlement_cadence
    when "once" then money_shows
    when "weekly" then money_shows.select { |s| s.date_and_time.to_date.beginning_of_week(SETTLEMENT_WEEK_STARTS_ON) == payment.due_date.beginning_of_week(SETTLEMENT_WEEK_STARTS_ON) }
    when "monthly" then money_shows.select { |s| s.date_and_time.to_date.beginning_of_month == payment.due_date.beginning_of_month }
    else money_shows.select { |s| s.date_and_time.to_date == payment.due_date }
    end
  end

  # What we keep out of the ticket money on a minus-fee settlement no matter how
  # the night sells: our fee for the shows this settlement covers. Only the
  # remainder we hand back waits on ticket sales — the fee never does (a night
  # that sells under it turns into a shortfall they owe us, see
  # ContractPaymentSyncService#face_the_money!). Nil when there's no fee to
  # name, so callers can fall back to "TBD" rather than claim a confident $0.
  def fee_held_back_for(payment)
    return nil unless ticket_revenue_minus_fee?

    shows = settlement_shows_for(payment)
    return nil if shows.empty?

    fee = flat_fee_for_shows(shows)
    fee.positive? ? fee : nil
  end

  # Pass the shows themselves where you have them: a per-show fee then counts
  # each show's own (Review the dates can set one, down to $0).
  def flat_fee_for_shows(shows_or_count)
    if shows_or_count.respond_to?(:each)
      shows = shows_or_count.to_a
      return shows.sum { |show| fee_for_show(show) }.round(2) if flat_fee_basis == "per_show" && shows.any?

      shows_or_count = shows.size
    end
    count = shows_or_count.to_i
    return 0.0 unless count.positive?
    return (flat_fee_per_show * count).round(2) if flat_fee_basis == "per_show"

    total = money_shows.size
    return 0.0 if total.zero?
    return flat_fee_amount.round(2) if count >= total

    (flat_fee_amount * count / total).round(2)
  end

  # The payments that carry this contract's core settlement, oldest first.
  # Revenue splits can run either direction and are named for the split;
  # minus-fee settlements are always us paying them and are named for the fee.
  # Direction-agnostic on purpose: a revenue split can run either way, and a
  # minus-fee settlement flips to face whichever way the money went (see
  # ContractPaymentSyncService#face_the_money!). Cancelled rows are history,
  # not settlements, and never pair with a show.
  def settlement_payments
    live = contract_payments.where.not(status: "cancelled")
    if ticket_revenue_minus_fee?
      live.where("amount_tbd = ? OR auto_shortfall = ? OR description LIKE ?", true, true, "Ticket revenue%")
          .order(:due_date)
    else
      # A whole-run minimum's top-up is never a night's settlement.
      live.where(amount_tbd: true)
          .or(live.where("description LIKE ?", "%Revenue Share%"))
          .where.not(description: RUN_GUARANTEE)
          .order(:due_date)
    end
  end

  # Find the matching ContractPayment for a given show based on settlement frequency
  def find_payment_for_show(show)
    return nil unless revenue_share? || ticket_revenue_minus_fee?
    # A night with its own rate (a rehearsal) isn't part of the settlement.
    return nil if separately_rated_event_types.include?(show.event_type)

    # First, try direct show_id link. A show carries more than its settlement:
    # a per-event service charge (Booth Tech) is tied to the same show, and a
    # bare find_by handed back whichever row Postgres returned first — so ticket
    # sales got written onto the Booth Tech charge and the settlement sat TBD.
    # Only a row that can BE a settlement answers here.
    direct = contract_payments.where(show_id: show.id)
                              .where.not(settlement_method: "payout_deduction")
                              .order(:id).to_a
                              .reject { |p| service_charge?(p) || period_settlement?(p) || run_guarantee_payment?(p) }
                              .first
    return direct if direct

    # A deal that settles once has a single payment covering every show, so
    # there's no per-show payment to find.
    return nil unless settles_periodically?

    settlement = settlement_cadence
    # Direction-agnostic: contracts can be incoming (contractor pays us) or outgoing (we pay contractor)
    revenue_payments = settlement_payments

    payment = case settlement
    when "per_event", "next_day", "same_day"
      # A per-event payment is due on its event's date, so match on that.
      # Positional pairing (kept as a fallback for deals whose due dates sit
      # off the event dates) drifts as soon as any settled payment drops out
      # of settlement_payments, linking a show to its neighbor's payment.
      # A payment already tied to another show is that show's, never this
      # one's by position (removing Sep 3's settlement handed its ticket money
      # to Jan 1's; FUNHAÜS, 2026-11-02).
      revenue_payments.detect { |p| p.due_date == show.date_and_time.to_date } ||
        begin
          all_shows = deal_shows_scope(linkable_shows).order(:date_and_time).to_a
          show_index = all_shows.index { |s| s.id == show.id }
          candidate = show_index ? revenue_payments.to_a[show_index] : nil
          candidate if candidate && (candidate.show_id.nil? || candidate.show_id == show.id)
        end
    when "weekly"
      show_week_start = show.date_and_time.to_date.beginning_of_week(SETTLEMENT_WEEK_STARTS_ON)
      revenue_payments.find { |p| p.due_date.beginning_of_week(SETTLEMENT_WEEK_STARTS_ON) == show_week_start }
    else # monthly
      show_month = show.date_and_time.to_date.beginning_of_month
      revenue_payments.find { |p| p.due_date.beginning_of_month == show_month }
    end

    # Link the show_id for future lookups if we found a match — but never to a
    # show that's been destroyed (the after_destroy sync lands here), which
    # would violate the contract_payments→shows FK. Only a one-night payment
    # is linked: a week's or a month's settlement covers every show in it, and
    # tying it to whichever show asked first made it read as that night's alone.
    if payment && payment.show_id.nil? && !show.destroyed? && PER_NIGHT_CADENCES.include?(settlement)
      payment.update_column(:show_id, show.id)
    end

    payment
  end

  # Get all shows that map to a given ContractPayment
  def shows_for_payment(payment)
    # If payment has a direct show link, use it (a period's settlement never
    # answers by one: see #period_settlement?)
    if payment.show_id.present? && !period_settlement?(payment)
      show = Show.includes(:show_financials).find_by(id: payment.show_id)
      return show ? [ show ] : []
    end

    settlement = settlement_cadence
    # The money set, deliberately the WIDE one: what a single settlement covers,
    # and what a period's settlement filters down from. Narrowing this would
    # quietly change what a settlement is worked out from.
    all_shows = deal_shows_scope(contract_shows).includes(:show_financials).order(:date_and_time).to_a

    # One settlement at the end covers the whole run.
    return all_shows unless settles_periodically?

    case settlement
    when "per_event", "next_day", "same_day"
      # A per-event payment is due on its event's date, so match on that;
      # positional pairing stays only as a fallback (see find_payment_for_show).
      show = all_shows.find { |s| s.date_and_time.to_date == payment.due_date }
      if show.nil?
        # Pairing by position is a guess, and this one gets written back as a
        # show_id below, so it may only guess among nights this contract
        # actually booked. On a returning production the wide set above also
        # holds earlier runs, and guessing into those is what linked a payment
        # to a show from the year before (see #linkable_shows).
        candidates = deal_shows_scope(linkable_shows).order(:date_and_time).to_a
        revenue_payments = settlement_payments.to_a
        payment_index = revenue_payments.index { |p| p.id == payment.id }
        show = payment_index ? candidates[payment_index] : nil
      end
      if show
        # Link for future lookups
        payment.update_column(:show_id, show.id) if payment.show_id.nil?
        [ show ]
      else
        []
      end
    when "weekly"
      week_start = payment.due_date.beginning_of_week(SETTLEMENT_WEEK_STARTS_ON)
      all_shows.select { |s| s.date_and_time.to_date.beginning_of_week(SETTLEMENT_WEEK_STARTS_ON) == week_start }
    else # monthly
      month_start = payment.due_date.beginning_of_month
      all_shows.select { |s| s.date_and_time.to_date.beginning_of_month == month_start }
    end
  end

  # Display helpers
  def display_name
    production_name.presence || contractor_name
  end

  def date_range
    return nil if contract_start_date.blank? || contract_end_date.blank?

    if contract_start_date == contract_end_date
      contract_start_date.strftime("%B %d, %Y")
    else
      "#{contract_start_date.strftime('%B %d')} - #{contract_end_date.strftime('%B %d, %Y')}"
    end
  end

  # Settlement-basis predicates. These read the v2 settlement_basis, which falls
  # back to the legacy payment_structure — so old and migrated contracts both work.
  def revenue_share?
    settlement_basis == "revenue_share"
  end

  def ticket_revenue_minus_fee?
    settlement_basis == "revenue_minus_fee"
  end

  def flat_fee_amount
    draft_payment_config["flat_fee_amount"].to_f
  end

  # --- Ticket-revenue-minus-fee: what the fee means and how often we settle ---

  # Whether flat_fee_amount is a per-show price or one whole-contract total.
  # "contract" is the default so contracts written before this existed keep
  # their meaning.
  def flat_fee_basis
    # New contracts default to per_show in the wizard UI and save it
    # explicitly. The fallback here stays "contract" on purpose: it's the
    # legacy interpretation for deals saved before the basis existed, and
    # flipping it would silently re-price their fee as per-show.
    draft_payment_config["flat_fee_basis"].presence || "contract"
  end

  # How often we hand back the remainder: "once" (one settlement at the end),
  # "per_event", "weekly" or "monthly". Defaults to "once" for the same reason.
  def flat_fee_settlement
    draft_payment_config["flat_fee_settlement"].presence || "once"
  end

  # The fee attributable to a single show. Every settlement deducts this times
  # the number of shows it covers, which is what makes a per-show fee and a
  # whole-contract total the same arithmetic: on a contract-total deal we just
  # spread the total across the shows first, so a run of N shows still deducts
  # exactly flat_fee_amount in the end.
  #
  # Canceled shows fall out of the denominator, so a contract-total fee stays
  # whole when a date drops while a per-show fee simply isn't charged for it.
  def flat_fee_per_show
    return flat_fee_amount if flat_fee_basis == "per_show"

    count = deal_shows_scope(contract_shows.where(canceled: false)).count
    return 0.0 if count.zero?

    (flat_fee_amount / count).round(2)
  end

  # How often the core settlement pays out, whichever basis this contract uses.
  # Revenue splits and minus-fee deals ask the same question in two different
  # config keys, so payment lookup can stay written once.
  def settlement_cadence
    if ticket_revenue_minus_fee?
      flat_fee_settlement
    else
      draft_payment_config["revenue_settlement"] || "monthly"
    end
  end

  # True when the deal settles show-by-show or period-by-period rather than in
  # a single payment at the end.
  def settles_periodically?
    settlement_cadence != "once"
  end

  # Whether this contract still has money going OUT that an incoming charge
  # could be netted out of: an outgoing payment that's pending, not yet in a
  # payout run, and actually carries an amount (or is waiting on one). Nothing pending, or a settlement
  # that came to nothing, means there is nothing to deduct from (see
  # ContractPayment#deduct_from_payout?). Not memoized — a settlement can flip
  # direction mid-request.
  def outgoing_settlement?
    rows = contract_payments.loaded? ? contract_payments.to_a : contract_payments.direction_outgoing.status_pending.to_a
    # One already in a payout run is spoken for: the run fixed what it nets.
    rows.any? do |p|
      p.direction_outgoing? && p.status_pending? && (p.amount_tbd? || p.amount.to_f.positive?) && !p.in_payout_run?
    end
  end

  # Can a service they owe us be netted out of a payout at all? Only when this
  # deal sends money their way — a live outgoing payment, or a deal configured
  # to pay them (before activation, when no payments exist yet). On a deal
  # where money only ever comes in, "taken out of their payout" settles nothing;
  # such a service is a direct charge and folds into the event's payment.
  def can_net_services_from_payout?
    outgoing_settlement? ||
      settlement_direction == "outgoing" ||
      (document_payments rescue []).any? { |p| p["direction"] == "outgoing" }
  end

  def settlement_cadence_label
    case settlement_cadence
    when "per_event", "same_day" then "After each show"
    when "next_day"              then "The day after each show"
    when "weekly"                then "Weekly"
    when "monthly"               then "Monthly"
    else                              "Once, at the end of the run"
    end
  end

  def revenue_share_percentage
    return nil unless revenue_share?
    draft_payment_config["revenue_our_share"].to_f
  end

  # What a revenue share is split on: the deal's "What are we splitting?"
  # answer. A tickets-minus-fee deal is always on ticket revenue.
  REVENUE_SOURCES = %w[ticket_sales tickets_and_products].freeze

  # Tickets only, unless the deal says tickets and products. "total_revenue"
  # was the old "Everything" card; door, bar and merchandise cards were offered
  # but never worked out separately, so they read as tickets.
  def self.normalized_revenue_source(value)
    %w[tickets_and_products total_revenue].include?(value.to_s) ? "tickets_and_products" : "ticket_sales"
  end

  def revenue_source
    return "ticket_sales" if ticket_revenue_minus_fee?

    self.class.normalized_revenue_source(draft_payment_config["revenue_source"])
  end

  # What #settled_revenue is called on screen.
  def settled_revenue_label
    revenue_source == "tickets_and_products" ? "Tickets and products" : "Ticket revenue"
  end

  # The part of one night's revenue this deal settles on. Tickets only by
  # default: products sold with tickets are other revenue, and they stay with
  # whoever sold them (Tim, 2026-10-25; a 60/40 split on show 2070 was handing
  # over 40% of the bottles too).
  def settled_revenue(financials)
    return 0.0 unless financials

    revenue_source == "tickets_and_products" ? financials.tickets_and_products_revenue : financials.primary_revenue.to_f
  end

  # --- Payment model v2: who sells tickets + settlement basis ---
  # Every contract's money flow is two orthogonal choices. Stored in
  # draft_payment_config; these getters fall back to the legacy payment_structure
  # so existing contracts keep working until the backfill task migrates them.

  # Who sells the tickets: "org" (we do), "contractor" (they do), or nil (this
  # deal doesn't involve tickets at all).
  #
  # This is a separate question from how the deal settles. We might sell the
  # tickets and keep every penny while they simply pay us a flat rental — so
  # this says who holds the ticket money and whether we need ticket tiers, not
  # who owes whom.
  def who_sells_tickets
    draft_payment_config["who_sells_tickets"].presence || legacy_who_sells_tickets
  end

  # The contract's answer to where its nights' tickets are, when we sell them
  # (Round 9 §3): on sale on CocoScout, set up on CocoScout with sales
  # closed, or not on CocoScout (tickets_url says where). Older contracts
  # only had the "list on CocoScout" switch, which meant set up, closed.
  COCOSCOUT_TICKETING_MODES = %w[on_sale setup_only none].freeze

  def cocoscout_ticketing_mode
    ContractTicketsAnswer.mode_of(draft_ticketing)
  end

  # The Tickets step's one answer, "Where do people get tickets for these
  # nights?", read out of what the contract stores (ContractTicketsAnswer):
  # on CocoScout, sold somewhere else by us, sold by the contractor, or no
  # tickets. Not answered on a brand-new draft.
  def tickets_answer
    ContractTicketsAnswer.read(who: tickets_seller, answered: tickets_answered?, ticketing: draft_ticketing,
                               contractor_url: draft_payment_config["contractor_tickets_url"], organization: organization)
  end

  # A contract that has taken effect has an answer, whatever it stored. A
  # draft has one once the step was saved; a draft from before the step
  # (we sell, and where was never said) has to pass through it.
  def tickets_answered?
    return true unless status_draft?
    return false unless draft_payment_config.key?("who_sells_tickets")

    tickets_seller != "org" || draft_ticketing.key?("cocoscout") || draft_ticketing.key?("list_on_cocoscout")
  end

  # Who sells, as the Tickets step stored it: an explicit "no tickets" (the
  # key present and empty) stays no tickets. who_sells_tickets fills an
  # empty answer from the deal, for contracts from before the question
  # existed; those have no key at all, and still read through it.
  def tickets_seller
    config = draft_payment_config
    config.key?("who_sells_tickets") ? config["who_sells_tickets"].presence : who_sells_tickets
  end

  # Why the deal no longer fits the Tickets answer, or nil when it does. A
  # split needs tickets, tickets minus our fee needs us selling them, and a
  # deal saved before the seller changed has its payments facing the wrong
  # way until Financials is saved again ("deal_needs_review").
  def deal_tickets_problem(config: draft_payment_config, structure: draft_payment_structure, who: tickets_seller)
    if structure == "revenue_share" && who.blank?
      "A revenue share needs tickets, and this contract has none. Choose how the money works again."
    elsif structure == "flat_fee" && config["flat_fee_direction"] == "ticket_revenue_minus_fee" && who != "org"
      "Tickets minus our fee only works when we sell the tickets. Choose how the money works again."
    elsif config["deal_needs_review"]
      "The Tickets answer changed after the deal was saved. Save Financials again so its payments follow."
    end
  end

  # Where tickets are sold when they aren't on CocoScout: the step's link when
  # we sell, the Financials step's when they do.
  def outside_tickets_url
    (org_sells_tickets? ? draft_ticketing["tickets_url"] : draft_payment_config["contractor_tickets_url"]).presence
  end

  # True when we're the ones selling, so this contract needs ticketing set up.
  def org_sells_tickets?
    who_sells_tickets == "org"
  end

  # Case 2: the contractor sells their own tickets on a revenue split, so they
  # self-report the sales and then owe us our cut. This is the only case where a
  # contractor enters ticket numbers themselves.
  def contractor_reports_sales?
    who_sells_tickets == "contractor" && revenue_share?
  end

  # True only when there's actually something left to report: a contractor-sells
  # revenue-share contract with at least one show whose sales aren't confirmed
  # yet. Once every show's sales are in (data_confirmed), we stop nagging — even
  # if the org, not the contractor, entered them. Drives the "report your sales"
  # prompt so it never appears on already-settled contracts.
  def pending_sales_report?
    return false unless contractor_reports_sales?

    contract_shows.any? do |show|
      financials = show.show_financials
      financials.nil? || !financials.data_confirmed?
    end
  end

  # "revenue_share" | "revenue_minus_fee" | "flat".
  def settlement_basis
    draft_payment_config["settlement_basis"].presence || legacy_settlement_basis
  end

  # Which way money flows for the core settlement.
  #
  # For a ticket split, it follows whoever holds the ticket money: we sell, so we
  # pay them their share (outgoing); they sell, so they pay us ours (incoming).
  # Ticket-revenue-minus-fee is always us selling and handing back the remainder.
  # A flat fee is independent of ticketing — a rental where we still sell the
  # tickets is money coming IN — so it uses its own stated direction. So does
  # a per-event fee, which has its own answer: it used to take the flat
  # fee's, which the form sends with every deal, so "We pay them" per event
  # made payments they owed us (found 2026-12-03).
  def settlement_direction
    case settlement_basis
    when "revenue_share"
      who_sells_tickets == "org" ? "outgoing" : "incoming"
    when "revenue_minus_fee"
      "outgoing"
    else
      return per_event_direction if per_event_deal?

      dir = draft_payment_config["flat_fee_direction"]
      dir.in?(%w[incoming outgoing]) ? dir : "incoming"
    end
  end

  # --- How they're allowed to pay us -----------------------------------------
  # Online is always available (that's the Stripe pay link). The rest are ways
  # money can reach us outside CocoScout, and the payer is only ever told about
  # the ones this contract allows. (Recording money that arrived is a separate
  # matter and is never gated by this — see ContractPayment::RECEIVED_PAYMENT_METHODS.)

  # Ways a contractor may pay us, defaulting to the org's policy.
  def accepted_payment_methods
    configured = draft_payment_config["accepted_payment_methods"]
    configured = organization&.default_contract_payment_methods if configured.blank?
    ([ "online" ] + (Array(configured) & OFFLINE_PAYMENT_METHODS)).uniq
  end

  # The allowed offline methods, in the order they're offered.
  def offline_payment_methods
    accepted_payment_methods - [ "online" ]
  end

  # The other ways the payer may settle up, as a sentence fragment for the pay
  # page and reminders — "Zelle or check", "cash, Zelle, or a bank transfer".
  # Nil when the contract is online-only, so nothing is shown but CocoScout.
  OFFLINE_PAYMENT_METHOD_PHRASES = {
    "check" => "check", "bank_transfer" => "a bank transfer", "cash" => "cash",
    "zelle" => "Zelle", "venmo" => "Venmo"
  }.freeze

  def offline_payment_methods_sentence
    phrases = offline_payment_methods.filter_map { |m| OFFLINE_PAYMENT_METHOD_PHRASES[m] }
    return nil if phrases.empty?

    phrases.to_sentence(two_words_connector: " or ", last_word_connector: ", or ")
  end

  # True when this contract allows money to reach us outside Stripe, so a
  # manager may record a payment by hand.
  def offline_payments_allowed?
    offline_payment_methods.any?
  end

  # What this contract books, in one line for the contractor's card:
  # "The Parlor at Stars & Garters · 7 bookings". Entire-venue rentals name
  # the venue whole. Nil when the contract books no space.
  def talent_booking_line
    rentals = space_rentals.to_a
    return nil if rentals.empty?

    places = rentals.map do |r|
      space = r.location_space&.name.presence || "Entire venue"
      [ space, r.location&.name ].compact.join(" at ")
    end.uniq
    [ places.to_sentence, pluralize_bookings(rentals.size) ].join(" · ")
  end

  def pluralize_bookings(count)
    "#{count} #{count == 1 ? 'booking' : 'bookings'}"
  end
  private :pluralize_bookings

  # A plain-English summary of the deal for the review step — every term that
  # was set on Financials, so nobody has to click back to check. Returns an
  # array of { label:, value: } with money pre-formatted.
  def deal_summary
    cfg = draft_payment_config
    lines = []

    who_sells_label = case who_sells_tickets
    when "org" then "We do"
    when "contractor" then "They do — they report their sales"
    else "No tickets on this deal"
    end
    lines << { label: "Who sells the tickets", value: who_sells_label }

    case draft_payment_structure
    when "flat_fee"
      deal_summary_flat_fee(cfg, lines)
    when "per_event"
      deal_summary_per_event(cfg, lines)
    when "revenue_share"
      deal_summary_revenue_share(cfg, lines)
    end

    methods = accepted_payment_methods.map do |m|
      m == "online" ? "online" : OFFLINE_PAYMENT_METHOD_LABELS[m]&.downcase
    end.compact
    lines << { label: "They may pay us by", value: methods.to_sentence }

    lines
  end

  # Flat-fee entries — supports one whole-contract fee, a uniform per-event fee,
  # or a per-event fee with a different price per event. Returns an array of
  # { "amount", "due_date", "show_index" } (show_index nil = whole contract).
  def flat_fee_entries
    entries = draft_payment_config["flat_fee_entries"]
    return entries if entries.is_a?(Array) && entries.any?

    [ { "amount" => flat_fee_amount, "due_date" => nil, "show_index" => nil } ]
  end

  def legacy_settlement_basis
    case draft_payment_structure
    when "revenue_share" then "revenue_share"
    when "flat_fee"
      draft_payment_config["flat_fee_direction"] == "ticket_revenue_minus_fee" ? "revenue_minus_fee" : "flat"
    else "flat" # per_event / custom → a list of flat amounts
    end
  end

  def legacy_who_sells_tickets
    case legacy_settlement_basis
    when "revenue_minus_fee" then "org"     # we sell, keep a fee, pay them the rest
    when "revenue_share" then "contractor"  # legacy rev-share was generated as incoming (they pay us)
    end
  end

  # Course runs already paid settle the contract's share for them (heals
  # runs paid before CourseOfferingPayout#settle_contract_payments! ran on
  # payment). Only pending payments are touched, so it's safe on every view.
  def sync_course_payouts_to_payments
    return if course_offerings.empty?

    CourseOfferingPayoutLineItem.joins(:course_offering_payout)
                                .where(course_offering_payouts: { course_offering_id: course_offerings.select(:id) })
                                .where(manually_paid: true).includes(course_offering_payout: :course_offering)
                                .find_each { |item| item.course_offering_payout.settle_contract_payments!(item) }
  end

  def keep_google_calendar
    GoogleCalendarFullSyncJob.perform_later(organization_id) if GoogleCalendarSync.on_for?(organization_id)
  end

  # The contract lands in the contractor's own organization, made for them
  # when they run none (ContractLanding); someone who runs one is offered
  # theirs to choose. Neither ever undoes the contract going live.
  # Sent for the contractor's signature: it gets its place in the
  # organization made for them, to be read and signed there
  # (ContractLanding.place!). Never undoes the sending.
  def place_with_contractor
    ContractLanding.place!(self)
  rescue StandardError => e
    Rails.logger.error("[Contract] #{id} place with contractor: #{e.class}: #{e.message}")
  end

  def offer_to_connect
    ContractLanding.arrive!(self) || ContractConnections.offer!(self)
  rescue StandardError => e
    Rails.logger.error("[Contract] #{id} offer to connect: #{e.class}: #{e.message}")
  end

  def offer_mailing_list
    ContractMailingLists.ensure!(self)
  rescue StandardError => e
    Rails.logger.error("[Contract] #{id} offer mailing list: #{e.class}: #{e.message}")
  end

  private

  # Who's on the other side of the deal, as the document names them.
  def counterparty_name
    contractor_name.presence || production_name.presence || production&.name.to_s
  end

  def deal_money(value)
    format("$%.2f", value.to_f)
  end

  # System-generated "Deal Terms" schedule appended to every signable document —
  # the concrete term, money terms, payment schedule, and services, straight from
  # the contract's own data so the numbers can't drift from a template's wording.
  def deal_terms_html
    esc = ->(s) { ERB::Util.html_escape(s.to_s) }
    out = +%(<hr><h3>Deal Terms</h3>)

    if contract_start_date && contract_end_date
      out << %(<p><strong>Term:</strong> #{esc.(contract_start_date.strftime("%B %-d, %Y"))} – #{esc.(contract_end_date.strftime("%B %-d, %Y"))}</p>)
    end

    summary_lines = (deal_summary rescue [])
    if summary_lines.any?
      out << "<ul>"
      summary_lines.each { |l| out << %(<li><strong>#{esc.(l[:label])}:</strong> #{esc.(l[:value])}</li>) }
      out << "</ul>"
    end

    payments = (document_payments rescue [])
    # Before signing, the rated dates' charges (a rehearsal at $25 an hour)
    # aren't payments yet; signing bills them (Tim, 2026-11-23).
    if status_draft?
      payments = (payments + draft_event_rate_charges).each_with_index.sort_by { |p, i| [ p["due_date"].to_s, i ] }.map(&:first)
    end
    if payments.any?
      out << "<h4>Payment schedule</h4><table><thead><tr><th>Item</th><th>Direction</th><th>Amount</th><th>Due</th></tr></thead><tbody>"
      payments.each do |p|
        direction = p["direction"] == "outgoing" ? "We pay them" : "They pay us"
        amount = p["amount_tbd"] ? "TBD" : deal_money(p["amount"])
        due =
          if p["settlement"] == "payout_deduction" then "Taken out of the next payment to #{esc.(contractor_name)}"
          elsif p["due_date"].present? then esc.(p["due_date"])
          else "—"
          end
        out << %(<tr><td>#{esc.(p["description"].presence || "Payment")}</td><td>#{direction}</td><td>#{amount}</td><td>#{due}</td></tr>)
      end
      out << "</tbody></table>"
    end

    # A template without the inline grid has no list of dates, so a show
    # running at its own time inside its booking is said here (Tim, 2026-11-20).
    show_times = document_bookings.sort_by { |b| b["starts_at"].to_s }.filter_map do |b|
      words = booking_show_time_words(b)
      at = parse_booking_time(b["starts_at"])
      next unless words && at

      ends = booking_end(b, at)
      booked = ends ? "booked #{at.strftime('%-l:%M %p')} to #{ends.strftime('%-l:%M %p')}" : "booked from #{at.strftime('%-l:%M %p')}"
      [ at.strftime("%a %b %-d, %Y"), "#{words}; #{booked}." ]
    end
    if show_times.any?
      out << "<h4>Show times inside the booking</h4><ul>"
      show_times.each { |date, words| out << %(<li><strong>#{esc.(date)}:</strong> #{esc.(words)}</li>) }
      out << "</ul>"
    end

    own_terms = status_draft? ? deal_terms_own_date_lines : []
    if own_terms.any?
      out << "<h4>Dates with their own terms</h4><ul>"
      own_terms.each { |date, words| out << %(<li><strong>#{esc.(date)}:</strong> #{esc.(words)}</li>) }
      out << "</ul>"
    end

    rates = draft_event_rates.select { |r| r["amount"].to_f.positive? }
    if rates.any?
      out << "<h4>Other events</h4><ul>"
      rates.each do |r|
        label = (EventTypes.labels[r["event_type"]] || r["event_type"].to_s.titleize).pluralize
        per = r["unit"] == "hourly" ? "an hour" : "each"
        who = r["direction"] == "outgoing" ? "we pay #{esc.(counterparty_name)}" : "#{esc.(counterparty_name)} pays us"
        how = if rate_prepaid?(r) then ", paid ahead in the payments for the events"
        elsif r["settlement"] == "payout_deduction" then ", taken out of their ticket share"
        else ""
        end
        out << %(<li><strong>#{esc.(label)}:</strong> #{who} #{deal_money(r["amount"])} #{per}#{how}. Not part of the ticket settlement.</li>)
      end
      out << "</ul>"
    end

    services = (draft_services rescue [])
    if services.any?
      out << "<h4>Services</h4><ul>"
      services.each do |s|
        qty = s["quantity"].to_f
        qty_label = qty > 1 ? " × #{qty.to_i == qty ? qty.to_i : qty}" : ""
        out << %(<li>#{esc.(s["name"])}#{qty_label} — #{deal_money(s["unit_price"])}#{s["unit"] == "hourly" ? "/hr" : ""}</li>)
      end
      out << "</ul>"
    end

    out
  end

  # [date, words] for each booked date priced its own way on Review the
  # dates ("$250 this date (usually $300 per event)"), so a template without
  # the inline grid still carries them.
  def deal_terms_own_date_lines
    draft_bookings.sort_by { |b| b["starts_at"].to_s }.filter_map do |booking|
      terms = date_terms_for_booking(booking["starts_at"])
      next if terms.except("note").empty?

      at = parse_booking_time(booking["starts_at"])
      next unless at

      line, usual, changed = date_terms_words(booking["event_type"].presence || "show", terms)
      next unless changed

      words = usual ? "#{line} (#{usual.sub(/\AUsually/, 'usually')})" : line
      words = "#{words}. #{terms['note']}" if terms["note"].present?
      [ at.strftime("%a %b %-d, %Y"), words ]
    end
  end

  # The inline "License Period and Fees" grid — the dates/stage/rent table a
  # template places itself via {{license_schedule}}. Built entirely from the
  # contract's own bookings + rent so it can't drift, and emitted as a plain
  # <table> the signing view and the PDF walker both already render.
  def license_schedule_html
    esc = ->(s) { ERB::Util.html_escape(s.to_s) }
    rows = license_schedule_rows
    # A show running at its own time inside the booking gets its own column,
    # and the booking's columns say they're the booking's (Tim, 2026-11-20).
    show_times = rows.any? { |r| r[:show_time] }
    money_head, mixed = license_money_heading(rows)
    heads = show_times ? [ "Dates", "Event", "Booking starts", "Booking ends", "Show time", "Stage", money_head ] : [ "Dates", "Event", "Start", "End", "Stage", money_head ]
    out = +%(<table><thead><tr>#{heads.map { |h| "<th>#{h}</th>" }.join}</tr></thead><tbody>)
    if rows.empty?
      out << %(<tr><td colspan="#{heads.size}">Dates to be confirmed.</td></tr>)
    else
      rows.each do |r|
        money = r[:rent]
        money = "#{r[:we_pay] ? 'We pay' : 'They pay'} #{money}" if mixed && money.start_with?("$")
        out << "<tr>"
        out << %(<td>#{esc.(r[:date])}</td><td>#{esc.(r[:event])}</td><td>#{esc.(r[:start])}</td><td>#{esc.(r[:end])}</td>)
        out << %(<td>#{esc.(r[:show_time] || "Same as the booking")}</td>) if show_times
        out << %(<td>#{esc.(r[:stage])}</td><td>#{esc.(money)}</td>)
        out << "</tr>"
      end
    end
    out << "</tbody></table>"
    # The minimum guarantee, per show or for the run, in words under the grid.
    out << %(<p><strong>Minimum guarantee.</strong> #{esc.(guarantee_sentences)}</p>) if guarantee_sentences
    # How the rated dates' charges in the Rent column are paid (Tim, 2026-11-23).
    (draft_event_rate_sentences + draft_prepaid_sentences).each { |sentence| out << %(<p>#{esc.(sentence)}</p>) }
    out << license_payment_schedule_html
    out
  end

  # A second grid, placed just below the dates/rent grid, listing when payments
  # fall due — deposits, installments, "half up front / half on opening". Rendered
  # only when there's a real dated schedule beyond the per-date rent already shown
  # above: pure revenue splits (TBD) don't count, and a per-event rent whose
  # payments all land on the booking dates is already visible in the Rent column,
  # so simple deals get no redundant table.
  def license_payment_schedule_html
    payments = license_concrete_payments
    return "" if payments.empty?

    booking_dates = license_booking_dates
    # Everything already shown as per-date rent above → nothing to add. On a
    # deal settled from ticket sales the Rent column never shows a payment, so
    # any there is (one added by hand) is listed here.
    return "" unless rent_from_ticket_sales? || payments.any? { |p| booking_dates.exclude?(p[:due]) }

    esc = ->(s) { ERB::Util.html_escape(s.to_s) }
    out = +%(<h4>Payment schedule</h4><table><thead><tr><th>Payment</th><th>Amount</th><th>Due</th></tr></thead><tbody>)
    payments.each do |p|
      out << %(<tr><td>#{esc.(p[:label])}</td><td>#{esc.(p[:amount])}</td><td>#{esc.(p[:due_label])}</td></tr>)
    end
    out << "</tbody></table>"
    out
  end

  # Concrete scheduled payments (real amount, real due date — not TBD revenue-share
  # placeholders), oldest first, shaped for the payment-schedule grid.
  def license_concrete_payments
    document_payments.filter_map do |p|
      next if p["amount_tbd"] || p["not_rent"]

      amount = p["amount"].to_f
      next unless amount.positive?

      due = parse_booking_time(p["due_date"])&.to_date
      next unless due

      { label: p["description"].presence || "Payment", amount: deal_money(amount),
        due: due, due_label: due.strftime("%b %-d, %Y") }
    end.sort_by { |p| p[:due] }
  end

  # The set of dates the bookings fall on (the rental date) — used to tell whether a
  # payment is "extra" (a deposit/installment worth its own row) or just per-date rent.
  def license_booking_dates
    document_bookings.filter_map { |b| parse_booking_time(b["starts_at"])&.to_date }
  end

  # The services being rendered on this contract, for the {{services}} token — the
  # deal's own service line items with quantity and rate. Renders its own heading
  # and nothing at all when there are no services, so the token leaves no orphan
  # header behind on a contract without any.
  def license_services_html
    services = (draft_services rescue [])
    return "" if services.blank?

    esc = ->(s) { ERB::Util.html_escape(s.to_s) }
    out = +%(<h4>Services</h4><ul>)
    services.each do |s|
      per = s["unit"] == "hourly" ? "/hr" : ""
      if s["per_event"] && s["events"].present?
        events = Array(s["events"])
        hours = events.sum { |e| e["hours"].to_f }
        detail = s["unit"] == "hourly" ? "#{events.size} events, #{hours.to_i == hours ? hours.to_i : hours} hrs total" : "#{events.size} events"
        # Some dates priced their own way: the rate is only usual, so say the total.
        rate = if events.any? { |e| e.key?("unit_price") }
          "usually #{deal_money(s["unit_price"])}#{per}, #{deal_money(Contract.service_line_total(s))} in all"
        else
          "#{deal_money(s["unit_price"])}#{per}"
        end
        out << %(<li>#{esc.(s["name"])} — #{detail} — #{rate}</li>)
      else
        qty = s["quantity"].to_f
        qty_label = qty > 1 ? " × #{qty.to_i == qty ? qty.to_i : qty}" : ""
        out << %(<li>#{esc.(s["name"])}#{qty_label} — #{deal_money(s["unit_price"])}#{per}</li>)
      end
    end
    out << "</ul>"
    out
  end

  # One grid row per booking (date-ordered), drawing only on data the contract
  # already holds. Rent per row is a concrete dated amount when the schedule has
  # one; otherwise it falls back to the deal's pricing expressed in words — a flat
  # fee, a per-event amount, or a revenue share ("50% of ticket sales"). Never
  # "TBD": the Rent cell always states how the money works.
  def license_schedule_rows
    rent_by_date = license_concrete_rent_by_date
    space_names = license_space_names
    rent_label = license_rent_label
    settled = license_settled_times

    document_bookings.filter_map do |b|
      # The contract licenses the whole booked slot (e.g. 8–11 PM), so Start and
      # End are the booking's; the show's own time within it (e.g. 9–10:30) is
      # its own column, so nobody signs without knowing when the show is.
      starts_at = parse_booking_time(b["starts_at"])
      next unless starts_at

      ends_at = booking_end(b, starts_at)
      space_id = (b["location_space_id"].presence || b["space_id"].presence)&.to_i

      {
        date: starts_at.strftime("%a %b %-d, %Y"),
        event: license_event_label(b),
        start: starts_at.strftime("%-l:%M %p"),
        end: ends_at ? ends_at.strftime("%-l:%M %p") : "—",
        show_time: booking_show_times(b)&.then { |t| [ t[:starts_at], t[:ends_at] ].compact.map { |x| x.strftime("%-l:%M %p") }.join("–") },
        stage: space_id ? (space_names[space_id] || "Stage") : "Entire venue",
        rent: settled.include?(starts_at.to_i) ? "Settled" : (license_date_rent(b) || rent_by_date[starts_at.to_date] || rent_label),
        we_pay: license_row_we_pay?(b)
      }
    end
  end

  # The money column is named by who pays: "Rent" when they pay us, "We
  # pay" when we pay them. A $100 fee to a performer sat under "Rent", as if
  # they paid it (Tim, 2026-12-20). Dates going both ways (we pay for the
  # shows, they pay for a rehearsal) make it "Payment", and each amount says
  # who pays it. Returns the heading and whether the cells say who pays.
  def license_money_heading(rows)
    ways = rows.map { |r| r[:we_pay] }.uniq
    ways = [ license_deal_we_pay? ] if ways.empty?
    return [ "Payment", true ] if ways.size > 1

    [ ways.first ? "We pay" : "Rent", false ]
  end

  # A date with its own rate (a rehearsal) goes that rate's way; every other
  # date goes the deal's way.
  def license_row_we_pay?(booking)
    rate = event_rate_for_type(booking["event_type"].presence || "show")
    return rate["direction"] == "outgoing" if rate

    license_deal_we_pay?
  end

  # Only a flat fee or a per-event fee can be ours to pay. A revenue share
  # and ticket revenue less our fee both read as our cut, which is rent.
  def license_deal_we_pay?
    cfg = draft_payment_config
    case draft_payment_structure
    when "flat_fee" then cfg["flat_fee_direction"] == "outgoing"
    when "per_event" then cfg["per_event_direction"] == "outgoing"
    else false
    end
  end

  # The dates whose money is done: paid, in a payout run, or with the
  # night's numbers confirmed. An amended contract still lists them, but
  # their Rent reads "Settled": what a past night came to isn't a term of
  # the contract going forward, and a bare "$215.00" didn't say who made it
  # (Tim, 2026-11-30). A draft has none.
  def license_settled_times
    return Set.new if status_draft?

    # Fresh rows, not the cached association: an amendment being previewed
    # has just rewritten them inside a savepoint.
    SpaceRental.where(contract_id: id).includes(:shows)
               .select { |r| ContractDateChanges.settled_for?(contract: self, rental: r, shows: r.shows.to_a) }
               .to_set { |r| r.starts_at.to_i }
  end

  # A date priced its own way on Review the dates reads its own price on the
  # document: a per-event date's own fee, a show's own fee on tickets minus
  # our fee, a show's own share. The rent grid used to read only the deal, so
  # dates marked $50 up or down showed the deal's price at Prepare (Tim,
  # 2026-11-19). nil when the date takes the deal's terms.
  def license_date_rent(booking)
    event_type = booking["event_type"].presence || "show"
    return license_rated_rent(booking) if event_rate_for_type(event_type)

    terms = license_date_terms(booking)
    case date_term_field(event_type)
    when :amount
      return nil unless terms.key?("amount")

      per_event_deal? ? deal_money(terms["amount"]) : "Ticket revenue less #{deal_money(terms['amount'])} fee"
    when :share
      return nil unless terms.key?("share")

      source = Contract.normalized_revenue_source(draft_payment_config["revenue_source"]) == "tickets_and_products" ? "ticket sales and products" : "ticket sales"
      "#{number_for(terms['share'])}% of #{source}"
    end
  end

  # A date's own terms: its show's once the contract is live, else the draft's.
  def license_date_terms(booking)
    booking["contract_terms"] || date_terms_for_booking(booking["starts_at"])
  end

  # A rehearsal (any kind of date with its own rate) is outside the deal: it
  # has no payment row of its own on the draft, so the deal's rent would land
  # on it. It costs its own rate, or that date's own terms: four hours at an
  # hourly rate, two of them included, read $300 (the per-show fee) on the
  # signed document instead of $60 (Tim, 2026-11-13).
  def license_rated_rent(booking)
    event_type = booking["event_type"].presence || "show"
    rate = event_rate_for_type(event_type)
    return nil unless rate

    terms = license_date_terms(booking)
    cost = if hourly_rated?(event_type)
      hourly_date_cost(event_type, terms, event_rate_hours(booking))
    else
      terms.key?("amount") ? terms["amount"].to_f : rate["amount"].to_f
    end
    deal_money(cost)
  end

  def parse_booking_time(value)
    return nil if value.blank?

    Time.zone.parse(value.to_s)
  rescue ArgumentError, TypeError
    nil
  end

  def booking_end(booking, starts_at)
    if booking["ends_at"].present?
      parse_booking_time(booking["ends_at"])
    elsif booking["duration"].present?
      starts_at + booking["duration"].to_f.hours
    end
  end

  # A readable event name for the grid: the booking's own event_type when it's a
  # real label, otherwise the production/show name, else a generic fallback.
  def license_event_label(booking)
    raw = booking["event_type"].to_s.strip
    return raw.tr("_", " ").split.map(&:capitalize).join(" ") if raw.present? && raw != "show"

    production_name.presence || production&.name.presence || "Performance"
  end

  # Concrete rent keyed by date, from the payment schedule. Per-event payments
  # carry a due_date on the event date, so this lines each booking up with its own
  # dollar figure. Only real, settled-in amounts land here — TBD/revenue-share
  # placeholders are skipped so they fall through to the worded pricing label.
  #
  # Never for a deal settled from ticket sales: its rent is the share or the
  # fee, in words, whatever is due that day.
  def license_concrete_rent_by_date
    return {} if rent_from_ticket_sales?

    document_payments.each_with_object({}) do |payment, map|
      next if payment["amount_tbd"] || payment["not_rent"]

      amount = (payment["amount"].to_f - payment["folded"].to_f).round(2)
      next unless amount.positive?

      date = parse_booking_time(payment["due_date"])&.to_date
      next unless date

      map[date] ||= deal_money(amount)
    end
  end

  def rent_from_ticket_sales?
    draft_payment_structure == "revenue_share" ||
      (draft_payment_structure == "flat_fee" && draft_payment_config["flat_fee_direction"] == "ticket_revenue_minus_fee")
  end

  # How the rent reads when there's no concrete dated amount — the deal's pricing
  # stated plainly, per payment structure. Never "TBD".
  def license_rent_label
    cfg = draft_payment_config
    case draft_payment_structure
    when "per_event"
      cfg["per_event_amount"].to_f.positive? ? deal_money(cfg["per_event_amount"]) : "—"
    when "flat_fee"
      license_flat_fee_rent(cfg)
    when "revenue_share"
      license_revenue_share_rent(cfg)
    else
      "—"
    end
  end

  # A flat fee shows the fee itself; the ticket-revenue-minus-fee variant says so.
  # Each date has its own row, so it never says "per show": the default fee
  # reads like a date's own fee, "Ticket revenue less $250.00 fee" (Tim,
  # 2026-11-19).
  def license_flat_fee_rent(cfg)
    return "—" unless cfg["flat_fee_amount"].to_f.positive?

    if cfg["flat_fee_direction"] == "ticket_revenue_minus_fee"
      "Ticket revenue less #{deal_money(cfg['flat_fee_amount'])} fee"
    else
      deal_money(cfg["flat_fee_amount"])
    end
  end

  # A revenue share reads as the venue's cut, e.g. "50% of ticket sales".
  def license_revenue_share_rent(cfg)
    share = (cfg["revenue_our_share"].presence || 50).to_i
    source = Contract.normalized_revenue_source(cfg["revenue_source"]) == "tickets_and_products" ? "ticket sales and products" : "ticket sales"
    "#{share}% of #{source}"
  end

  # Names for the stages referenced by the bookings, in one query.
  def license_space_names
    ids = document_bookings.filter_map { |b| (b["location_space_id"].presence || b["space_id"].presence)&.to_i }.uniq
    return {} if ids.empty?

    LocationSpace.where(id: ids).pluck(:id, :name).to_h
  end

  def deal_summary_flat_fee(cfg, lines)
    if cfg["flat_fee_direction"] == "ticket_revenue_minus_fee"
      fee = deal_money(cfg["flat_fee_amount"])
      fee = "#{fee} per show" if flat_fee_basis == "per_show"
      lines << { label: "How the money works",
                 value: "They keep the ticket revenue, less our #{fee} fee" }
      lines << { label: "Settled", value: settlement_cadence_label }
      return
    end

    direction = cfg["flat_fee_direction"] == "outgoing" ? "we pay them" : "they pay us"
    lines << { label: "How the money works", value: "Flat fee of #{deal_money(cfg['flat_fee_amount'])} — #{direction}" }

    return unless cfg["flat_fee_has_deposit"].to_s == "true"

    deposit = if cfg["flat_fee_deposit_amount"].to_f.positive?
      deal_money(cfg["flat_fee_deposit_amount"])
    elsif cfg["flat_fee_deposit_percent"].to_f.positive?
      "#{cfg['flat_fee_deposit_percent']}%"
    end
    lines << { label: "Deposit", value: [ deposit, "upfront" ].compact.join(" ") } if deposit
  end

  def deal_summary_per_event(cfg, lines)
    direction = cfg["per_event_direction"] == "outgoing" ? "we pay them" : "they pay us"
    lines << { label: "How the money works", value: "#{deal_money(cfg['per_event_amount'])} per event — #{direction}" }

    timing = case cfg["per_event_timing"]
    when "upfront" then "All upfront"
    when ContractPaymentPlan::PLAN_TIMING then payment_plan_words || "In a few payments"
    else "Event by event"
    end
    lines << { label: "Paid", value: timing }

    if cfg["per_event_has_discount"].to_s == "true" && cfg["per_event_discount_percent"].to_f.positive?
      lines << { label: "Volume discount", value: "#{cfg['per_event_discount_percent']}% off" }
    end
  end

  def deal_summary_revenue_share(cfg, lines)
    our = cfg["revenue_our_share"].presence || 50
    their = cfg["revenue_their_share"].presence || (100 - our.to_i)
    source = Contract.normalized_revenue_source(cfg["revenue_source"]) == "tickets_and_products" ? "ticket sales and products" : "ticket sales"
    lines << { label: "How the money works", value: "Revenue share on #{source} — we keep #{our}%, they keep #{their}%" }

    lines << { label: "Minimum guarantee", value: guarantee_sentences } if revenue_guarantee?

    settlement = {
      "same_day" => "Settled same day", "next_day" => "Settled next business day",
      "weekly" => "Settled weekly", "monthly" => "Settled monthly"
    }[cfg["revenue_settlement"]]
    lines << { label: "Settlement", value: settlement } if settlement
  end

  def sync_contractor_info
    return unless contractor_id.present?

    # If contractor is set, ensure contractor_name comes from the contractor
    self.contractor_name = contractor.name if contractor_name.blank? || contractor_id_changed?

    # Optionally sync contact info from contractor if not set on contract
    if contractor_email.blank? && contractor.email.present?
      self.contractor_email = contractor.email
    end
    if contractor_phone.blank? && contractor.phone.present?
      self.contractor_phone = contractor.phone
    end
    if contractor_address.blank? && contractor.address.present?
      self.contractor_address = contractor.address
    end
  end

  def create_records_from_draft!
    rentals = []

    draft_bookings.each do |booking|
      starts_at = Time.zone.parse(booking["starts_at"])

      # Handle both data formats: ends_at directly, or duration-based calculation
      ends_at = if booking["ends_at"].present?
        Time.zone.parse(booking["ends_at"])
      else
        duration_hours = booking["duration"].to_f
        starts_at + duration_hours.hours
      end

      # Get location_id (required) and space_id (optional for "Entire venue")
      location_id = booking["location_id"]
      space_id = booking["location_space_id"] || booking["space_id"]
      space_id = nil if space_id.blank? # Convert empty string to nil

      # Handle event_starts_at if different from rental start
      event_starts_at = booking["event_starts_at"].present? ? Time.zone.parse(booking["event_starts_at"]) : nil
      event_ends_at = booking["event_ends_at"].present? ? Time.zone.parse(booking["event_ends_at"]) : nil

      rental = space_rentals.create!({
        location_id: location_id,
        location_space_id: space_id,
        starts_at: starts_at,
        ends_at: ends_at,
        event_starts_at: event_starts_at,
        event_ends_at: event_ends_at,
        notes: booking["notes"],
        confirmed: true,
        # Honor an override chosen in the wizard. Offline activation sets the
        # transient attr; e-sign persists it in draft_data because the rentals
        # aren't created until the counterparty signs, long after that choice.
        allow_overlap: allow_overlap || draft_data["allow_overlap"] == true
      })

      event_type = booking["event_type"] || "show"
      rentals << { rental: rental, event_type: event_type, terms: date_terms_for_booking(booking["starts_at"]) }
    end

    # Create payments from draft payments, each date at its own fee.
    created_payments = []
    billed_draft_payments.each do |payment|
      # The plan's payments are made from the shows, below.
      next if payment["plan_part"]

      created_payments << contract_payments.create!(
        description: payment["description"],
        amount: payment["amount"],
        amount_tbd: payment["amount_tbd"] || false,
        direction: payment["direction"],
        due_date: payment["due_date"],
        notes: payment["notes"]
      )
    end

    # Always create a production and shows for all bookings
    created_shows = []
    if rentals.any?
      prod_data = draft_data["production"] || {}
      # Reuse an existing production rather than creating a duplicate:
      #   1. one already attached to this contract, or
      #   2. one the user explicitly chose to link when starting the contract.
      # Only create a fresh third_party production when neither exists.
      linked_production_id = draft_data["link_production_id"].presence
      production = self.production
      production ||= organization.productions.find_by(id: linked_production_id) if linked_production_id
      production ||= organization.productions.create!(
        name: production_name.presence || prod_data["name"].presence || contractor_name,
        production_type: "third_party",
        contact_email: contractor_email
      )

      # A new contract for a shelved show brings it back (finishing a contract
      # archives its production; see complete!).
      production.unarchive! if production.archived?

      # Attach this contract to that production (a production can carry many contracts).
      update!(production: production) unless self.production_id == production.id

      # The people staged on the wizard's "Who's on this contract" step.
      apply_draft_people!

      rentals.each do |info|
        rental = info[:rental]
        # The show represents the event, so it runs at the event time when one
        # was set within the booked slot — not the whole slot.
        show = production.shows.create!(
          date_and_time: rental.effective_event_starts_at,
          duration_minutes: rental.effective_duration_minutes,
          location: rental.location,
          location_space: rental.location_space,
          space_rental: rental,
          event_type: info[:event_type],
          contract_terms: info[:terms]
        )
        created_shows << show
      end
    end

    # Services become their own billable payments (this is what "Tech" never
    # did). Billed AFTER show creation so per-event service payments can carry
    # their show's id and land on the event's date. Rates for non-ticketed
    # events (a rehearsal fee) bill the same way, one per night of that type.
    bill_services!(draft_services + event_rate_service_lines)
    # A deal paid in a few payments: each its share of the dates' fees.
    settle_payment_plan!

    # Link per-event payments to their corresponding shows
    link_payments_to_shows(created_payments, created_shows)
    # A whole-run minimum's top-up sits on the last show (ContractRevenueGuarantee).
    @preloaded_money_shows = nil
    link_run_guarantee!

    # The production's ticketing, when it asked to sell on CocoScout.
    TicketListingSync.for_contract(self)
  end

  # The people staged on the wizard's "Who's on this contract" step
  # (draft_people: user_id or email, and a name), put on the contract the
  # moment it takes effect (ContractPeopleAdder): contract people, never
  # production team members (Tim, 2026-10-17), even on a draft staged
  # before then under the old Team step. One bad entry, a user since
  # deleted or a dead address, never blocks activation; e-sign activation
  # has no Current.user, so the adder's `by` may be nil.
  def apply_draft_people!
    draft_people.each do |member|
      user = member["user_id"].present? ? User.find_by(id: member["user_id"]) : nil
      person = member["person_id"].present? ? Person.find_by(id: member["person_id"]) : nil
      next if user.nil? && person.nil? && member["email"].blank?

      ContractPeopleAdder.add!(self, by: Current.user, user: user, person: person, email: member["email"], name: member["name"])
    rescue StandardError => e
      Rails.logger.warn("[contract #{id}] couldn't put #{member['name'] || member['email']} on the contract: #{e.message}")
    end
  end

  # The wizard's staged people. Drafts from before 2026-10-17 staged them
  # under "team"; they count the same.
  def draft_people
    Array(draft_data["people"] || draft_data["team"]).select { |member| member.is_a?(Hash) }
  end

  # Everyone who sees this contract on My: the contractor's person, then the
  # contract people, each once.
  def people_with_access
    ([ contractor&.person ] + contract_people.includes(:person).map(&:person)).compact.uniq
  end

  # Whether one of these people is the contractor (the payee), not just on the contract.
  def payee_among?(people_ids)
    contractor&.person_id.present? && people_ids.map(&:to_i).include?(contractor.person_id)
  end
  public :draft_people, :people_with_access, :payee_among?

  # Link per-event contract payments to their corresponding shows by matching dates
  def link_payments_to_shows(payments, shows)
    return if payments.empty? || shows.empty?

    settlement = draft_payment_config["revenue_settlement"] || "monthly"
    structure = draft_payment_structure

    # Only link for per-event or per-event revenue share settlements
    per_event_structures = %w[per_event]
    per_event_settlements = %w[per_event same_day next_day]

    # A flat fee per show is one payment for each show, due on its date,
    # and each is for that show (Tim, 2026-12-29: two New Year's Eve acts'
    # fees pointed at no show, so Payouts called them due before the night).
    flat_per_show = structure == "flat_fee" && flat_fee_basis == "per_show"
    should_link = per_event_structures.include?(structure) || flat_per_show ||
                  (structure == "revenue_share" && per_event_settlements.include?(settlement))
    return unless should_link

    # A cancelled night is never the answer for a NEW link: its money is
    # already attributed (or there is none), and pairing a live payment to it
    # points that payment at a show nobody is going to play. Links that already
    # exist are left alone — cancelling a settled date has to keep its link.
    # Nights with their own rate are outside the deal; its payments never pair
    # with them.
    rated = separately_rated_event_types
    sorted_shows = shows.reject { |s| s.canceled || rated.include?(s.event_type) }.sort_by(&:date_and_time)
    return if sorted_shows.empty?
    # Per-event payments are named for their event date now (e.g. "Jul 1 event"),
    # so match the word case-insensitively; revenue-share ones are amount_tbd.
    sorted_payments = payments.select { |p| flat_per_show || p.amount_tbd? || p.description&.downcase&.include?("event") || p.description&.downcase&.include?("revenue share") }
                              .select(&:due_date).sort_by(&:due_date)

    # Pair each payment with the show on its due date — a per-event payment is
    # due on its event's date. Pairing by position corrupted amended contracts:
    # the amendment relinks only PENDING payments while `shows` is the whole
    # run, so with one show already settled every later payment linked to the
    # show one slot back — and the financials sync then wrote one show's money
    # onto the next show's payment. Links a payment already carries (from the
    # sync or a manager) are kept, not rewritten.
    linked_show_ids = sorted_payments.filter_map(&:show_id).to_set
    unclaimed_shows = sorted_shows.reject { |s| linked_show_ids.include?(s.id) }
    matched = sorted_payments.filter_map do |payment|
      next if payment.show_id.present?

      show = unclaimed_shows.find { |s| s.date_and_time.to_date == payment.due_date }
      next unless show

      unclaimed_shows.delete(show)
      [ payment, show ]
    end

    # A deal whose due dates don't sit on event dates still pairs 1:1 when the
    # lists line up exactly (the create path always passes complete lists).
    # Never a flat fee per show: its payments pair by date alone, so a deposit is left as it is.
    if !flat_per_show && matched.empty? && linked_show_ids.empty? && sorted_payments.size == sorted_shows.size
      matched = sorted_payments.zip(sorted_shows)
    end

    matched.each { |payment, show| payment.update_column(:show_id, show.id) }
  end
end
