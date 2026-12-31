# frozen_string_literal: true

class ContractPayment < ApplicationRecord
  belongs_to :contract
  belongs_to :show, optional: true

  # This payment's slot in a payout run, if it's been added to one. dependent:
  # :destroy so removing it detaches from the run (see PayoutContribution).
  has_one :payout_contribution, as: :source, dependent: :destroy

  # A correction to a settlement that was already paid when its day was
  # reopened (ContractSettlementCorrection): the difference, as a payment of
  # its own beside the one that stays as it was paid.
  belongs_to :correction_of, class_name: "ContractPayment", optional: true
  # Who last changed what's owed by hand (change_amount!).
  belongs_to :amount_changed_by, class_name: "User", optional: true
  has_many :corrections, class_name: "ContractPayment", foreign_key: :correction_of_id, dependent: :nullify, inverse_of: :correction_of

  # Its invoice, once anyone has opened it (Invoice.for!). The invoice
  # outlives the payment, void, so its number is never reused.
  has_one :invoice, inverse_of: :contract_payment

  # Direction: whether they pay us or we pay them
  enum :direction, {
    incoming: "incoming",  # They pay us (rental fee, deposit)
    outgoing: "outgoing"   # We pay them (services, reimbursements)
  }, prefix: :direction

  # Payment status
  enum :status, {
    pending: "pending",
    paid: "paid",
    overdue: "overdue",
    cancelled: "cancelled"
  }, default: :pending, prefix: :status

  # How an incoming payment is settled: they pay it directly (pay link /
  # recorded payment), or it's taken out of their payout when their revenue
  # share joins a payout run (see ContractorPayoutRunService).
  SETTLEMENT_METHODS = %w[direct payout_deduction].freeze

  # Ways money owed TO us can arrive outside CocoScout's Stripe rail, as a
  # manager records them — [label, value], in the order offered. Recording is
  # a statement of fact and is never gated by what the contract told the payer
  # they may use (Contract::OFFLINE_PAYMENT_METHODS is that policy). Venmo and
  # Zelle stay here for hand-recording even though nothing settles through them.
  RECEIVED_PAYMENT_METHODS = [
    [ "Cash", "cash" ],
    [ "Check", "check" ],
    [ "Zelle", "zelle" ],
    [ "Venmo", "venmo" ],
    [ "Bank transfer", "bank_transfer" ],
    [ "Other", "other" ]
  ].freeze

  # Ways a payment is settled without any money arriving: a charge netted out
  # of their share on a payout run, a share that went toward what they owed,
  # a course's settlement paid inside its course payout.
  NETTED_PAYMENT_METHODS = %w[payout_deduction offset course_payout set_to_zero].freeze
  # Settled at $0 by a manager: nothing was paid and nothing is owed.
  SET_TO_ZERO = "set_to_zero"

  # Paid with money that actually arrived (a pay link, or recorded by hand),
  # as opposed to settled by netting. A charge deducted from a payout is
  # settled, but nobody paid it (Tim, 2026-11-08).
  scope :money_arrived, -> {
    where.not(payment_method: NETTED_PAYMENT_METHODS).or(where(payment_method: nil))
  }

  validates :amount, presence: true, numericality: { greater_than_or_equal_to: 0 }
  validates :amount, numericality: { greater_than_or_equal_to: 0 }, unless: :amount_tbd?
  validates :due_date, presence: true
  validates :direction, presence: true
  validates :settlement_method, inclusion: { in: SETTLEMENT_METHODS }

  # Contract money that moved outside CocoScout's rail reaches the books from
  # here (BooksOutsidePoster decides whether a ledger row already covers it).
  after_commit -> { BooksOutsidePoster.post_contract_payment!(self) }, on: %i[create update]
  after_commit -> { BooksOutsidePoster.remove_contract_payment!(self) }, on: :destroy
  after_commit -> { CocoScoutLedgerPoster.post_for!(self) }, if: -> { (saved_changes.keys & %w[stripe_fee_cents amount]).any? }
  # Whoever paid gets a receipt, however the money arrived: online, or
  # recorded by hand. Netting it out of their payout isn't a payment from them.
  after_commit -> { ContractPaymentReceiptJob.perform_later(id) }, on: :update,
               if: -> { saved_change_to_status?(to: "paid") && direction_incoming? && !payment_method.in?(%w[payout_deduction set_to_zero]) }
  before_destroy -> { invoice&.void!("Removed from the contract") }

  scope :upcoming, -> { status_pending.where("due_date >= ?", Date.current).order(:due_date) }
  scope :overdue, -> { status_pending.where("due_date < ?", Date.current).order(:due_date) }
  scope :by_due_date, -> { order(:due_date) }

  # --- Folded service charges ---------------------------------------------------
  # A per-event service they pay us for (a booth tech on the night) is billed
  # INSIDE that event's payment, not beside it: "$350 rent + $50 booth tech" is
  # one $400 payment with one pay link. `components` remembers what was folded
  # in — [{ "kind" => "service", "name" => "Booth Tech", "amount" => 50.0,
  # "billed_for" => "2026-10-10" }] — so the row can say "incl. Booth Tech $50"
  # and an amendment can unfold and re-bill exactly what it added.

  def service_components
    Array(components).select { |c| c["kind"] == "service" }
  end

  # Whole payments folded in by hand (see merge_in!) — each remembers the row
  # it used to be: name, base amount, original due date, show.
  def merged_components
    Array(components).select { |c| c["kind"] == "merged" }
  end

  def components_total
    (service_components + merged_components).sum { |c| c["amount"].to_f }.round(2)
  end

  # The payment's own amount before anything folded into it.
  def base_amount
    (amount.to_f - components_total).round(2)
  end

  def includes_services?
    service_components.any?
  end

  def combined?
    merged_components.any?
  end

  # A name that stands on its own away from the contract page, where a bare
  # description tells the payer nothing: "Event 2 fee" → "Event 2 fee —
  # Oct 19, 2026". The event's own date when the payment is tied to a show,
  # the due date otherwise; descriptions already carrying a date keep it
  # ("Oct 1 — 70% to them" doesn't become "… — Oct 1, 2026").
  def display_name
    self.class.dated_label(description.presence || "Payment", show&.date_and_time&.to_date || due_date)
  end

  def self.dated_label(name, date)
    return name if date.nil? || name.match?(/\d{4}/) || name.match?(/\b#{date.strftime('%b %-d')}\b/)
    "#{name} — #{date.strftime('%b %-d, %Y')}"
  end

  # What a payment covers, as [label, amount] rows — its own fee first, then
  # every folded service and combined payment, each dated the same way.
  # Empty when nothing is folded in.
  def breakdown_items
    return [] unless includes_services? || combined?

    items = [ [ display_name, base_amount ] ]
    (service_components + merged_components).each do |c|
      date = (Date.parse(c["billed_for"].to_s) rescue nil)
      items << [ self.class.dated_label(c["name"].to_s, date), c["amount"].to_f ]
    end
    items
  end

  # "incl. Booth Tech $50.00" / "incl. Booth Tech $50.00 and Sound $25.00"
  def folded_services_summary
    return nil unless includes_services? || combined?

    parts = (service_components + merged_components).map { |c| "#{c['name']} #{ActiveSupport::NumberHelper.number_to_currency(c['amount'].to_f)}" }
    "incl. #{parts.to_sentence}"
  end

  # Fold a service charge into this payment: the amount grows, the component is
  # remembered. Only for a pending payment nobody has collected or committed.
  def fold_service!(name:, amount:, billed_for: nil)
    raise ArgumentError, "can't fold into a settled payment" unless status_pending? && !in_payout_run?

    update!(amount: (self.amount.to_f + amount.to_f).round(2),
            components: Array(components) + [ { "kind" => "service", "name" => name, "amount" => amount.to_f.round(2), "billed_for" => billed_for&.to_s }.compact ])
  end

  # Take service charges back out (an amendment re-billing them). Returns the
  # amount removed.
  def unfold_services!(names)
    names = Array(names).map(&:to_s)
    keep, drop = Array(components).partition { |c| c["kind"] != "service" || !names.include?(c["name"].to_s) }
    removed = drop.sum { |c| c["amount"].to_f }.round(2)
    return 0.0 if drop.empty?

    update!(amount: (amount.to_f - removed).round(2), components: keep)
    removed
  end

  # --- Combined payments --------------------------------------------------------
  # Several small invoices on different days (rehearsal rent, a booth tech, the
  # event itself) can be folded by hand into ONE payment: one amount, one pay
  # link, one row on their side, due on the host's date. Reversed by
  # split_merged!.

  # Only money nobody has touched can move: pending, paid directly (deduction
  # charges net against settlements and must stay their own rows), a real
  # amount (not TBD, not a ticket-synced settlement the financials rewrite),
  # not committed to a payout run, and no checkout in flight.
  def combinable?
    status_pending? && settlement_method == "direct" && !amount_tbd? &&
      !auto_shortfall? && !revenue_share? && !in_payout_run? &&
      stripe_checkout_session_id.blank? && !plan_part?
  end

  # --- A deal paid in a few payments --------------------------------------
  # One of the dated payments a per-event deal is split into
  # (ContractPaymentPlan): a share of every date's fee, not one date's. Marked
  # by a { "kind" => "plan", "part" => 2 } component, which carries no money
  # of its own. Contract#settle_payment_plan! keeps its amount true, so it
  # never folds a service in and is never combined by hand.
  def plan_part
    Array(components).find { |c| c["kind"] == "plan" }&.dig("part")
  end

  def plan_part?
    plan_part.present?
  end

  # Fold other pending payments into this one. Their folded services move over
  # intact — name and billed_for survive, so an amendment can still unfold and
  # re-bill them — and each base amount is remembered as a "merged" component,
  # so the row can say what's inside and split_merged! can put everything back.
  # The absorbed rows are deleted; any pay links issued for them die with them.
  def merge_in!(others)
    others = Array(others).uniq - [ self ]
    raise ArgumentError, "nothing to combine" if others.empty?
    raise ArgumentError, "this payment can't be combined" unless combinable?

    transaction do
      others.each do |other|
        unless other.combinable? && other.contract_id == contract_id && other.direction == direction
          raise ArgumentError, "#{other.description.presence || 'a payment'} can't be combined into this one"
        end

        merged = { "kind" => "merged", "name" => (other.description.presence || "Payment"),
                   "amount" => other.base_amount, "billed_for" => other.due_date.to_s }
        merged["show_id"] = other.show_id if other.show_id
        update!(amount: (amount.to_f + other.amount.to_f).round(2),
                components: Array(components) + other.service_components + [ merged ])
        # Its invoice, if anyone opened it, now points at this one: an old
        # link to it shows this payment's invoice.
        other.invoice&.void!("Combined into #{Invoice.for!(self).display_number}", combined_into: self)
        other.destroy!
      end
    end
    self
  end

  # Undo merge_in!: every merged component becomes its own pending payment
  # again, taking back the service charges billed for its date. The host
  # shrinks back to its own amount plus its own services.
  def split_merged!
    raise ArgumentError, "no combined payments to split" unless combined?
    raise ArgumentError, "this payment can't be split right now" unless status_pending? && !in_payout_run? && stripe_checkout_session_id.blank?

    transaction do
      merged, keep = Array(components).partition { |c| c["kind"] == "merged" }
      removed_total = 0.0

      merged.each do |m|
        date = (Date.parse(m["billed_for"].to_s) rescue nil)
        services, keep = keep.partition do |c|
          c["kind"] == "service" && date && c["billed_for"].to_s == m["billed_for"].to_s
        end
        row_amount = (m["amount"].to_f + services.sum { |c| c["amount"].to_f }).round(2)
        removed_total += row_amount

        contract.contract_payments.create!(
          description: m["name"],
          amount: row_amount,
          direction: direction,
          settlement_method: settlement_method,
          due_date: date || due_date,
          show_id: m["show_id"],
          components: services
        )
      end

      update!(amount: (amount.to_f - removed_total).round(2), components: keep)
    end
    self
  end

  # Check if this payment amount is to be determined (e.g., revenue share)
  def amount_tbd?
    amount_tbd
  end

  # Check if this is a revenue share payment (amount determined after events)
  def revenue_share?
    description&.downcase&.include?("revenue share")
  end

  # Check if payment is overdue
  def overdue?
    status_pending? && due_date < Date.current && !nothing_to_hand_back? && !nothing_to_collect? && !awaiting_their_share?
  end

  # Money they owe us that came to exactly $0, like a split of a night that
  # sold nothing: there is nothing to collect, chase, or remind anyone about
  # (Tim, 2026-12-11). Any contract: $0 is never something to collect.
  # MoneyTodoService.all_incoming leaves these out the same way.
  def nothing_to_collect?
    status_pending? && direction_incoming? && !amount_tbd? && amount.to_f.zero?
  end

  # A charge that comes out of their share is settled when a share comes due,
  # not on its own date: the part of Nov 18's Booth Tech that Nov 18's share
  # couldn't cover carries forward as "Booth Tech balance — Nov 18, 2026",
  # dated Nov 18, and comes out of Nov 25's share. While a share is still to
  # come it isn't late, and nobody should chase it (Tim, 2026-11-20). With no
  # share left to take it from, deduct_from_payout? turns false and it is an
  # ordinary charge again, late from its date.
  def awaiting_their_share?
    deduct_from_payout?
  end

  # Late in a way anyone can do something about. Money sitting in a payout run
  # that's already been submitted is on its way — the several days a bank takes
  # to clear it aren't lateness — so calendars and rows don't flag it. A run
  # still in draft IS chaseable: somebody has to send it.
  def late?
    overdue? && payout_stage != :in_flight
  end

  # A settlement that resolved to exactly nothing: on a ticket-revenue deal, the
  # night covered our fee to the penny, so there is nothing to hand back and
  # nothing to collect. Not late, not "set an amount" — done.
  def nothing_to_hand_back?
    status_pending? && direction_outgoing? && !amount_tbd? && amount.to_f.zero? &&
      (contract.ticket_revenue_minus_fee? || contract.revenue_share?)
  end

  # A settlement worked out from ticket sales for a show still to come: its
  # amount is sales so far, which can still change or be refunded before the
  # night, so it isn't owed yet (Tim, 2026-10-11: It Left The Group Chat's
  # advance sales sat in Payouts' To pay). It's payable once the show is over.
  def settles_after_show?
    return false unless direction_outgoing? && status_pending?
    return false unless amount_tbd? || notes.to_s.include?("Auto-calculated from show financials")
    return false unless contract&.revenue_share? || contract&.ticket_revenue_minus_fee?

    # A week's or a month's settlement waits for the last night it covers.
    last_night = if contract.period_settlement?(self)
      contract.settlement_shows_for(self).filter_map(&:date_and_time).max
    else
      show&.date_and_time
    end
    last_night ? last_night > Time.current : (due_date.present? && due_date > Date.current)
  end

  # Where an outgoing payment stands, said to the person it pays (Tim,
  # 2026-11-22), the same on My Contracts and My Payments: key, words, and a
  # tone for its chip. Nil for an incoming or cancelled payment.
  PayeeStage = Data.define(:key, :words, :tone) do
    def paid? = %i[deposited sent by_hand paid into_balance].include?(key)
    def on_its_way? = key == :on_its_way
  end

  def payee_stage(today = Date.current)
    return nil unless direction_outgoing? && !status_cancelled?

    day = ->(date) { date&.strftime("%b %-d") }
    item = payout_contribution&.payout_batch_item
    return PayeeStage.new(:returned, "Returned by the bank", :returned) if item&.returned?

    if status_paid?
      if payment_method.in?(OFFLINE_PAYOUT_METHODS)
        how = { "check" => "check", "cash" => "cash", "other" => "another way" }.fetch(payment_method, payment_method.titleize)
        return PayeeStage.new(:by_hand, [ "Paid by #{how}", day.(paid_date) ].compact.join(" "), :neutral)
      end
      return PayeeStage.new(:into_balance, "Paid into #{item.payee.name}", :balance) if item&.payee.is_a?(Organization)

      case item&.deposit_stage(today)
      when :deposited then return PayeeStage.new(:deposited, "Deposited #{day.(item.deposited_at)}", :deposited)
      when :on_its_way then return PayeeStage.new(:on_its_way, "On its way, about #{day.(item.expected_deposit_date)}", :on_its_way)
      when :sent then return PayeeStage.new(:sent, "Sent #{day.(item.paid_at)}", :deposited)
      end
      return PayeeStage.new(:paid, [ "Paid", day.(paid_date) ].compact.join(" "), :deposited)
    end

    if item
      batch = item.payout_batch
      return PayeeStage.new(:on_its_way, "On its way", :on_its_way) unless batch.open?

      return PayeeStage.new(:on_run, [ "On the", day.(batch.payday), "payout run" ].compact.join(" "), :approved)
    end
    return PayeeStage.new(:after_show, "After the show", :neutral) if settles_after_show? || awaiting_amount?

    PayeeStage.new(:due, due_date ? "Due #{day.(due_date)}" : "Scheduled", :neutral)
  end

  # Whether this payment has been added to a payout run.
  def in_payout_run?
    payout_contribution.present?
  end

  def correction? = correction_of_id.present?

  # Paid as Tim means it (2026-11-04): settled, or on a payout run that was
  # submitted. Only a draft run can still change.
  def paid_or_submitted?
    return true if status_paid?

    batch = payout_contribution&.payout_batch
    batch.present? && !batch.open?
  end

  # A settlement whose amount is still waiting on ticket sales.
  def awaiting_amount?
    amount_tbd? && amount.to_f.zero?
  end

  # On a minus-fee settlement, the fee we keep out of the night's ticket money.
  # It's ours however the night sells — one that sells under it turns into a
  # shortfall they owe us — so no screen has to say a flat "TBD" about this
  # part. Only the remainder handed back waits on sales. Nil when there's no
  # fee to name, and never on an incoming row (a shortfall carries a real
  # amount, and the fee isn't what it's collecting).
  def guaranteed_fee
    return nil unless awaiting_amount? && direction_outgoing?

    contract.fee_held_back_for(self)
  end

  # Collected through CocoScout's rail: the payer paid our Stripe balance, so
  # CocoScout is holding this money FOR the org until it's remitted onward.
  # Hand-recorded money (a check) never sat with us and never remits.
  def collected_online?
    status_paid? && direction_incoming? && stripe_checkout_session_id.present?
  end

  # Where the org's remittance of this collected money stands: :to_pay (not on
  # a run yet — including a failed run handing it back), :in_draft, :in_flight,
  # or :paid once it reached the org's bank. :in_balance when the org pools
  # (ticketing on): the money stays in its CocoScout balance and never rides a
  # run, so there's nothing to add (Stars & Garters, 2026-10-25: "Add to payout
  # run" said Added and did nothing). Nil for money we never held.
  def remittance_stage
    return nil unless collected_online?

    contribution = payout_contribution
    return (CocoScoutBalance.pooled?(contract.organization) ? :in_balance : :to_pay) unless contribution

    MoneyTodoService.payout_bucket(contribution.payout_batch,
                                   paid: contribution.payout_batch_item&.paid? || false)
  end

  # Where a payment sits in the payout machinery: nil when it isn't in a run at
  # all (or its run failed/was canceled, which hands it back to us), :in_draft
  # when it's staged in a run nobody has submitted yet, :in_flight once the run
  # is funded and the money is moving. A payment past its due date but sitting
  # in a submitted run isn't late in any way anyone can act on — it's on its
  # way, and saying "overdue" about it is just wrong.
  def payout_stage
    batch = payout_contribution&.payout_batch
    return nil unless batch

    stage = MoneyTodoService.payout_bucket(batch, paid: status_paid?)
    stage if %i[in_draft in_flight].include?(stage)
  end

  # Money they owe us that we've agreed to net out of their payout instead of
  # invoicing. Only meaningful on incoming payments.
  #
  # It also takes a payout to deduct from. A contract with no outgoing money —
  # a rental where they only ever pay us — can never net this out (the netting
  # runs off an outgoing payment joining a run, see ContractorPayoutRunService),
  # so the charge would sit forever with no pay link and no way to record it.
  # Treat it as an ordinary invoice instead.
  def deduct_from_payout?
    return false unless direction_incoming? && settlement_method == "payout_deduction"

    # A week in progress that faces us for now still carries its charges:
    # they settle with the week, whichever way it ends up facing.
    contract.outgoing_settlement? || contract.shortfall_in_progress_for?(self)
  end

  # Settled by being netted out of the counterparty's payout run. Display-only
  # for traceability — the run's contributions and ledger entries carry the
  # actual money movement.
  def mark_paid_via_deduction!(reference: nil)
    update!(status: :paid, paid_date: Date.current, payment_method: "payout_deduction", reference_number: reference)
  end

  # The run that netted this charge never paid (its draft was discarded), so
  # nothing was netted after all: the charge is owed again, and nets against
  # the share the next time it joins a run.
  def undo_deduction!
    return unless direction_incoming? && status_paid? && payment_method == "payout_deduction"

    update!(status: :pending, paid_date: nil, payment_method: nil, reference_number: nil)
  end

  # --- Running balances ---------------------------------------------------------
  #
  # When a share is smaller than what they owe, the share covers part of a
  # charge and the rest carries forward as a running balance: the covered part
  # stays on the original row (paid by deduction) and the remainder becomes a
  # new pending row, "Rehearsal balance — Oct 8, 2026", that the next share
  # keeps chipping down (see ContractorPayoutRunService.settle_as_wash!).
  BALANCE_SEPARATOR = " — "
  BALANCE_SUFFIX = " balance"
  # Before running balances, a partly covered charge was rewritten in place:
  # "Rehearsal — Sep 6, 2026 ($34.00 offset against payout)", flipped to direct.
  LEGACY_OFFSET_SUFFIX = /\s*\(\$[\d,]+(?:\.\d+)? offset against payout\)\z/

  # "Rehearsal — Oct 8, 2026" → "Rehearsal balance — Oct 8, 2026". A charge
  # with no event date ("Tech service") takes its due date.
  def self.balance_description(description, due_date)
    base = description.to_s.sub(LEGACY_OFFSET_SUFFIX, "")
    name, date = base.split(BALANCE_SEPARATOR, 2)
    name = name.to_s.delete_suffix(BALANCE_SUFFIX).presence || "Service"
    date = date.presence || due_date&.strftime("%b %-d, %Y")
    [ "#{name}#{BALANCE_SUFFIX}", date ].compact.join(BALANCE_SEPARATOR)
  end

  # A remainder carried forward from a charge a share only partly covered —
  # in either shape. The event it belongs to is already billed: an amendment
  # must never destroy it or bill the event again.
  def carried_balance?
    desc = description.to_s
    desc.match?(LEGACY_OFFSET_SUFFIX) ||
      desc.split(BALANCE_SEPARATOR, 2).first.to_s.end_with?(BALANCE_SUFFIX)
  end

  # The description of the charge this row bills for, as bill_services! wrote
  # it: a balance row or a legacy offset row maps back to its event's charge.
  def billed_description
    desc = description.to_s.sub(LEGACY_OFFSET_SUFFIX, "")
    name, date = desc.split(BALANCE_SEPARATOR, 2)
    return desc unless date && name.end_with?(BALANCE_SUFFIX)

    "#{name.delete_suffix(BALANCE_SUFFIX)}#{BALANCE_SEPARATOR}#{date}"
  end

  # --- Paying us online -------------------------------------------------------

  # Whether this payment can be collected through a pay link: money owed TO us,
  # still outstanding, and with a settled amount to charge.
  def collectable_online?
    direction_incoming? && status_pending? && !amount_tbd? && amount.to_f.positive? &&
      !deduct_from_payout?
  end

  # The secret in the shareable /pay/contract/:token link. Minted on first use
  # and then stable, so a link the org already sent keeps working.
  def payment_token!
    return payment_token if payment_token.present?

    # Retry rather than trust a single draw — the column is uniquely indexed.
    begin
      update!(payment_token: SecureRandom.urlsafe_base64(24))
    rescue ActiveRecord::RecordNotUnique
      retry
    end
    payment_token
  end

  def amount_cents
    (amount.to_f * 100).round
  end

  # Records an online payment. Idempotent on the checkout session, so a webhook
  # arriving twice (or racing the success page) settles this once.
  def mark_paid_online!(checkout_session_id:, payment_intent_id: nil)
    return false if status_paid?

    update!(
      status: :paid,
      paid_date: Date.current,
      payment_method: "online",
      reference_number: payment_intent_id,
      stripe_checkout_session_id: checkout_session_id,
      stripe_payment_intent_id: payment_intent_id
    )
    true
  end

  # Whose money this is: the organization that wrote the contract.
  def organization = contract&.organization

  # What CocoScout owes the organization for this payment: what the contractor
  # paid, less what Stripe took to process it. CocoScout keeps no margin here.
  def remittable_cents
    [ amount_cents - stripe_fee_cents.to_i, 0 ].max
  end

  # Marks this payment paid when its payout run pays out (called from
  # PayoutBatchService.settle_item_sources!). Display-only for traceability —
  # the PayoutBatchItem posts the single debiting ledger entry, so this must not
  # touch the ledger.
  def mark_paid_via_payout_run!(reference_id: nil)
    # A deduction line's source is an INCOMING payment already settled by the
    # netting (or carrying a live remainder) — the run paying out must never
    # relabel it as a Stripe payment or resurrect a paid one.
    return if direction_incoming? || status_paid?

    update!(status: :paid, paid_date: Date.current, payment_method: "stripe", reference_number: reference_id)
  end

  # The run that paid this came back — the payee's bank rejected the deposit.
  # Only undoes what a payout run itself did; money recorded by hand or settled
  # by deduction is left alone.
  def mark_unpaid_via_payout_run!
    return unless status_paid? && payment_method == "stripe"

    update!(status: :pending, paid_date: nil, payment_method: nil, reference_number: nil)
  end

  # --- Paying them outside CocoScout -----------------------------------------
  # The payout run is the normal way money we owe reaches a contractor, but it
  # can only reach someone who's connected a bank. When they haven't, the money
  # still has to get to them somehow — Zelle, a check, cash — and that has to be
  # recordable here or the payment stays "due" forever.

  # Ways a manager may say they paid someone by hand. Mirrors the show payout
  # rail's manual methods; the org still has to turn each one on in Money
  # settings (Organization#offline_payout_method_choices) before it's offered.
  OFFLINE_PAYOUT_METHODS = %w[cash check zelle venmo other].freeze

  # Money we handed them outside CocoScout. Nothing posts to the ledger: an
  # outgoing contract payment only accrues a balance when it joins a run (that's
  # where ContractorPayoutRunService posts the `earning` entry), so one settled
  # by hand has nothing to offset. Services this contract meant to net out of
  # the payment settle here too — they were waiting on a payout run that is now
  # never coming, and leaving them pending would quietly cost the org the fee.
  def pay_offline!(method:, paid_on: Date.current, reference: nil, deductions: [])
    transaction do
      deductions.each do |charge|
        charge.mark_paid_via_deduction!(
          reference: "Netted out of #{description.presence || 'settlement'} paid #{paid_on.strftime('%b %-d, %Y')}"
        )
      end
      update!(status: :paid, paid_date: paid_on, payment_method: method, reference_number: reference)
    end
  end

  # How a settled incoming payment arrived, for history rows: the offline
  # method when it was recorded by hand, otherwise the rail it moved on.
  def received_via_label
    return nil unless status_paid?

    offline_payment_method_label ||
      case payment_method
      when "online" then "Paid online"
      when "payout_deduction" then "Deducted from payout"
      when SET_TO_ZERO then "Set to $0"
      end
  end

  # Paid by hand rather than through a payout run or a pay link: money we
  # handed them, or money they brought us (a bank transfer included).
  def paid_offline?
    status_paid? && payment_method.in?(OFFLINE_PAYOUT_METHODS | RECEIVED_PAYMENT_METHODS.map(&:last))
  end

  # How the money moved, for the paid badge. Nil for methods that speak for
  # themselves (a payout run, a pay link).
  def offline_payment_method_label
    return nil unless paid_offline?
    return "Another way" if payment_method == "other"

    RECEIVED_PAYMENT_METHODS.to_h.invert[payment_method] || payment_method.titleize
  end

  # Money they owe us that an invoice can ask for: a real amount they pay
  # directly (not netted out of their payout), not cancelled.
  def invoiceable?
    direction_incoming? && !amount_tbd? && amount.to_f.positive? && !status_cancelled? &&
      !deduct_from_payout? && payment_method != "payout_deduction"
  end

  # Mark as paid
  def mark_paid!(paid_on: Date.current, method: nil, reference: nil, amount: nil)
    attrs = {
      status: :paid,
      paid_date: paid_on,
      payment_method: method,
      reference_number: reference
    }
    if amount.present?
      attrs[:amount] = amount.to_f
      attrs[:amount_tbd] = false
    end
    update!(attrs)
  end

  # --- Changing what's owed --------------------------------------------------
  #
  # A manager changes what they owe us and leaves a note (Tim, 2026-11-22):
  # less, or $0 when the organization won't collect it at all, like the last
  # $24.00 of a rehearsal no share was left to cover. At $0 the payment is
  # settled with nothing paid: no longer overdue, the pay link stops, its
  # invoice is voided, and the books drop what it would have earned
  # (BooksOutsidePoster posts nothing for $0). Any other amount is what's
  # owed from now on. Changing it back from $0 makes it owed again.
  # Returns false with errors when the amount isn't a number of $0 or more.
  def change_amount!(amount:, note:, by:)
    value = BigDecimal(amount.to_s.delete(",$ "), exception: false)
    if value.nil? || value.negative?
      errors.add(:amount, "must be $0.00 or more")
      return false
    end

    value = value.round(2)
    transaction do
      attrs = { amount_change_note: note.to_s.strip.presence, amount_changed_at: Time.current, amount_changed_by: by }
      # The amount it was before anyone changed it, kept through later changes.
      attrs[:amount_before_change] = amount_before_change || self.amount
      if value.zero?
        attrs.merge!(amount: 0, amount_tbd: false, status: :paid, paid_date: Date.current, payment_method: SET_TO_ZERO, reference_number: nil)
      else
        attrs.merge!(amount: value, amount_tbd: false)
        attrs.merge!(status: :pending, paid_date: nil, payment_method: nil) if set_to_zero?
      end
      update!(attrs)
      invoice&.void!("Set to $0") if value.zero?
    end
    true
  end

  # Settled at $0 by a manager: nothing more is owed.
  def set_to_zero?
    status_paid? && payment_method == SET_TO_ZERO
  end

  # Money they owe us that a manager may change (change_amount!): still owed
  # and paid directly, or already set to $0. A charge waiting to come out of
  # their share settles with the share instead.
  def amount_changeable?
    return false unless direction_incoming?

    set_to_zero? || (status_pending? && !amount_tbd? && !deduct_from_payout? && !in_payout_run?)
  end

  # Display helpers
  def formatted_amount
    prefix = direction_incoming? ? "+" : "-"
    "#{prefix}$#{'%.2f' % amount}"
  end

  # Compute a suggested amount based on contract terms and show financials.
  # Returns { amount: Float, explanation: String, shows: [...] } or nil.
  def suggested_amount_from_financials
    return nil unless amount_tbd? && contract
    # A whole-run minimum's top-up is worked out once every date is in.
    return nil if contract.run_guarantee_payment?(self)

    linked_shows = contract.shows_for_payment(self)
    shows_with_data = linked_shows.select { |s| s.show_financials&.has_data? }
    return nil if shows_with_data.empty?

    total_revenue = shows_with_data.sum { |s| contract.settled_revenue(s.show_financials) }
    config = contract.draft_payment_config
    structure = contract.draft_payment_structure

    suggested = case structure
    when "revenue_share"
      pct = direction_incoming? ? config["revenue_our_share"].to_f : config["revenue_their_share"].to_f
      # Show by show: a date can have its own share (Review the dates).
      calculated = if contract.guarantee_per_show?
        contract.settled_share_amount(shows_with_data)
      else
        shows_with_data.sum do |show|
          show_pct = direction_incoming? ? contract.our_share_for(show) : contract.their_share_for(show)
          contract.settled_revenue(show.show_financials) * show_pct / 100.0
        end.round(2)
      end
      { amount: calculated, explanation: "#{pct.round(0)}% of revenue" }
    when "per_event"
      per_event_amt = config["per_event_amount"].to_f
      if per_event_amt > 0
        { amount: linked_shows.sum { |show| contract.per_event_amount_for(show) }.round(2), explanation: "$#{'%.2f' % per_event_amt} per event" }
      end
    when "flat_fee"
      flat_amt = config["flat_fee_amount"].to_f
      fee_direction = config["flat_fee_direction"]
      if fee_direction == "ticket_revenue_minus_fee" && flat_amt > 0
        # Only the fee for the shows this payment settles, so a weekly
        # settlement deducts that week's shows rather than the whole run's.
        fee = contract.flat_fee_for_shows(shows_with_data)
        contractor_amount = [ (total_revenue - fee).round(2), 0 ].max
        { amount: contractor_amount, explanation: "Ticket revenue minus $#{'%.2f' % fee} fee" }
      elsif flat_amt > 0
        { amount: flat_amt, explanation: "Flat fee" }
      end
    end

    if suggested
      suggested[:shows] = shows_with_data
      suggested[:total_revenue] = total_revenue
    end

    suggested
  end

  def status_badge_class
    case status
    when "paid" then "badge-success"
    when "pending" then overdue? ? "badge-danger" : "badge-warning"
    when "overdue" then "badge-danger"
    when "cancelled" then "badge-secondary"
    else "badge-secondary"
    end
  end
end
