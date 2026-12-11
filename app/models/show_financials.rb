# frozen_string_literal: true

class ShowFinancials < ApplicationRecord
  belongs_to :show

  has_one :production, through: :show
  has_many :expense_items, -> { ordered }, dependent: :destroy
  # Ticket sales, one line per source. The lines are the truth; ticket_count and
  # ticket_revenue below are rollups of them (recalculate_ticket_totals!), kept
  # because everything from contract settlements to the per-ticket payout
  # methods reads those two columns.
  has_many :ticket_sales_lines, -> { ordered }, dependent: :destroy

  # A new row with no amount is a line nobody filled in (the category box always has a value).
  accepts_nested_attributes_for :expense_items, allow_destroy: true, reject_if: ->(attrs) { attrs["id"].blank? && attrs["amount"].blank? }
  # The worksheet sends a row for every ticket source; a new one with no
  # tickets and no money is simply a source that sold nothing.
  accepts_nested_attributes_for :ticket_sales_lines, allow_destroy: true,
                                reject_if: ->(attrs) { attrs[:tickets_sold].to_i.zero? && attrs[:amount].to_f.zero? }

  REVENUE_TYPES = %w[ticket_sales flat_fee].freeze

  validates :show_id, uniqueness: true
  validates :revenue_type, inclusion: { in: REVENUE_TYPES }, allow_nil: true
  validates :ticket_count, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :ticket_revenue, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :flat_fee, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :other_revenue, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :expenses, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  # Contract payment sync - update revenue-share contract payments if financial data is removed
  after_destroy :sync_contract_payments_on_destroy
  # Confirming a show's money (or taking the confirm back, or marking it no
  # revenue) is what makes a night that sold nothing count (has_data?), so
  # its contract share is worked out then. Sales already work it out as they
  # come in; a $0 night never did, and its share sat blank and turned
  # overdue after the day was settled (Dan Feltey's Dec 5; Tim, 2026-12-11).
  after_save :sync_contract_payments_on_confirm, if: -> { saved_change_to_data_confirmed? || saved_change_to_non_revenue_override? }
  # The books (Books stage B): what this show took in elsewhere and what it
  # cost, restated whenever the worksheet changes.
  after_save { self.class.post_to_books_after_commit(id) }
  after_commit :remove_from_books, on: :destroy

  def post_to_books
    BooksOutsidePoster.post_financials!(self)
  end

  # One posting per save, however many lines it wrote: a worksheet saved
  # with fifteen lines used to restate the show in the books sixteen times,
  # once for itself and once per line. The worksheet and each of its lines
  # ask here as they're written, and the show is posted once, as it stands,
  # when their transaction commits. A rollback posts nothing.
  def self.post_to_books_after_commit(id)
    return if id.nil?

    transaction = ActiveRecord::Base.current_transaction
    return find_by(id: id)&.post_to_books if transaction.closed?

    waiting = (ActiveSupport::IsolatedExecutionState[:show_financials_to_post] ||= {})
    key = [ transaction.uuid, id ]
    return if waiting[key]

    waiting[key] = true
    transaction.after_commit do
      waiting.delete(key)
      find_by(id: id)&.post_to_books
    end
    transaction.after_rollback { waiting.delete(key) }
  end

  def remove_from_books
    BooksOutsidePoster.remove_financials!(self)
  end

  # True when a contractor self-reported these figures (Case 2), rather than a
  # manager entering them.
  def contractor_reported?
    contractor_reported_at.present?
  end

  # Revenue type helpers
  def ticket_sales?
    revenue_type.nil? || revenue_type == "ticket_sales"
  end

  def flat_fee?
    revenue_type == "flat_fee"
  end

  # Normalized expense details - always returns an array
  def normalized_expense_details
    normalize_details(expense_details)
  end

  # Normalized other revenue details - always returns an array
  def normalized_other_revenue_details
    normalize_details(other_revenue_details)
  end

  # Donations given for the show, the line Ticketing keeps up.
  def donation_revenue = TicketSalesSync.kept_cents(self, TicketSalesSync::DONATIONS_LABEL) / 100.0

  # What a "tickets and products" split takes: everything the show took in
  # but its donations, which are never split (Tim, 2026-12-08).
  def tickets_and_products_revenue = total_revenue.to_f - donation_revenue

  # Primary revenue based on type
  def primary_revenue
    if flat_fee?
      flat_fee || 0
    else
      ticket_revenue || 0
    end
  end

  # Calculate other revenue from details if present, otherwise use stored amount
  def calculated_other_revenue
    details = other_revenue_details
    # Handle case where data is stored as hash (from form params) instead of array
    details = details.values if details.is_a?(Hash)

    if details.is_a?(Array) && details.any?
      details.sum do |item|
        if item.is_a?(Hash)
          item["amount"].to_f
        else
          0
        end
      end
    else
      other_revenue || 0
    end
  end

  # Calculate expenses from expense_items (preferred) or legacy expense_details
  #
  # items_total lets a caller that has already summed the expense items for many
  # rows at once hand the answer in. Preloading alone isn't enough: `any?` is
  # free on a loaded association but `sum(:amount)` still issues SQL, so a
  # batcher would pay one query per row anyway. nil means "no items" and falls
  # through to the legacy JSONB path, matching the `any?` branch below.
  def calculated_expenses(items_total: nil)
    return items_total.to_f if items_total

    # Prefer expense_items if present
    if expense_items.loaded? ? expense_items.any? : expense_items.exists?
      return expense_items.loaded? ? expense_items.sum { |i| i.amount.to_f } : expense_items.sum(:amount).to_f
    end

    # Fall back to legacy JSONB expense_details
    details = expense_details
    # Handle case where data is stored as hash (from form params) instead of array
    details = details.values if details.is_a?(Hash)

    if details.is_a?(Array) && details.any?
      details.sum do |item|
        if item.is_a?(Hash)
          item["amount"].to_f
        elsif item.is_a?(String)
          # Handle case where item is a JSON string
          parsed = JSON.parse(item) rescue nil
          parsed.is_a?(Hash) ? parsed["amount"].to_f : 0
        else
          0
        end
      end
    else
      expenses || 0
    end
  end

  # Total revenue from all sources
  def total_revenue
    primary_revenue + calculated_other_revenue
  end

  # Recompute the two cached ticket columns from the lines. Called from
  # TicketSalesLine on every save and destroy, so the cache has exactly one
  # write path and can't drift.
  #
  # update_columns rather than update!: it skips validations and callbacks (no
  # recursion back through the lines) while still setting the attributes on the
  # receiver — which matters, because ShowFinancialsController#update calls
  # ContractPaymentSyncService immediately after saving and that service reads
  # total_revenue off this very object.
  #
  # A row with no lines is left alone. Financials entered before sources existed
  # keep the figures they were given, the same way calculated_expenses falls
  # back to the legacy expense_details.
  #
  # A fresh query rather than ticket_sales_lines.reload: this runs from each
  # line's after_save while nested attributes may still be saving the rest,
  # and reloading an association mid-save can drop lines not saved yet.
  #
  # emptied: the last line was just removed, so the rollup of nothing is zero
  # (otherwise the deleted line's figures would live on as a typed total).
  def recalculate_ticket_totals!(emptied: false)
    lines = TicketSalesLine.where(show_financials_id: id).to_a
    return if lines.empty? && !emptied

    update_columns(
      ticket_count: lines.sum { |l| l.tickets_sold.to_i },
      ticket_revenue: lines.sum { |l| l.amount.to_d },
      updated_at: Time.current
    )
  end

  # Calculate production expense allocations for this show.
  # allocated:, like items_total: above, lets a batched caller supply a figure it
  # already fetched for every show in one grouped query.
  def calculated_production_expenses(allocated: nil)
    return allocated.to_f if allocated

    show.production_expense_allocations.sum(:allocated_amount).to_f
  end

  # Net revenue after expenses and production expense allocations
  def net_revenue
    total_revenue - calculated_expenses - calculated_production_expenses
  end

  # Check if we have enough data to calculate payouts
  def complete?
    # If user explicitly confirmed the data is complete, trust that
    return true if data_confirmed?

    if flat_fee?
      flat_fee.present? && flat_fee > 0
    else
      # For ticket sales, we need at least ticket revenue (count can be 0 for free shows)
      ticket_revenue.present? && ticket_revenue >= 0
    end
  end

  # Check if data has been entered (not just defaults)
  def has_data?
    data_confirmed? ||
      (flat_fee? && flat_fee.to_f > 0) ||
      ticket_count.to_i > 0 ||
      ticket_revenue.to_f > 0 ||
      calculated_other_revenue > 0 ||
      calculated_expenses > 0
  end

  private

  def sync_contract_payments_on_destroy
    # When financial data is deleted, sync contract payments to reset TBD flags
    show&.send(:sync_contract_payments)
  end

  def sync_contract_payments_on_confirm
    return unless show

    # The show reads its money through this record, as it stands now.
    show.association(:show_financials).target = self
    show.send(:sync_contract_payments)
  end

  # Normalize details data - converts hash to array if needed
  def normalize_details(details)
    return [] if details.blank?
    return details.values if details.is_a?(Hash)
    return details if details.is_a?(Array)
    []
  end
end
