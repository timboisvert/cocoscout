# frozen_string_literal: true

# The single source of truth for "what still needs doing about money?" —
# financials nobody has entered, payouts nobody has sent, money nobody has
# collected. Used by the Money hub and by the three pages it links to.
#
# It exists because the same questions were being asked in several places with
# slightly different SQL. "This show still needs financials" was written four
# times, with two different cutoffs and two different opinions about canceled
# shows, so the count on the Money page and the count on the Financials page
# could legitimately differ by a show. A hub that disagrees with the page it
# links to is worse than no hub, so the definitions live here now and every
# screen asks the same question.
#
#   MoneyTodoService.shows_awaiting_financials(productions)  # the predicate, anywhere
#   MoneyTodoService.new(user:, organization:, row_limit: 5) # the hub's three sections
#
# row_limit truncates each section's `items` and nothing else — `count` and
# `amount` always describe the whole set, so a hub showing five rows still says
# "23" and still totals all 23.
class MoneyTodoService
  include Rails.application.routes.url_helpers

  # How far ahead the hub looks for money owed to us. Overdue always counts,
  # whatever the horizon.
  INCOMING_HORIZON = 30.days

  # How far ahead "to pay" looks when it says what's due right now. Money
  # already earned — a show that's happened, a course that's run — is due the
  # moment it's calculated; a contract payment is due once its date lands
  # inside this window (or it never had one). Everything else is owed, but
  # later: it sits in the Upcoming column, never in To pay. To pay means
  # "you can go pay this now" (Tim, 2026-11-02).
  DUE_SOON_HORIZON = 7.days

  # count/amount describe everything; items is what's rendered (possibly fewer).
  # due_soon_amount is amounts[:to_pay]: what can be paid right now.
  Section = Struct.new(:count, :amount, :amounts, :columns, :items,
                       :overdue_count, :overdue_amount, :due_soon_amount, keyword_init: true) do
    def any? = count.to_i.positive?
    def truncated? = count.to_i > items.size
  end

  # --- The canonical predicates -------------------------------------------
  #
  # Class-level so a page can adopt one without paying to build the others.

  # Revenue shows that have already started but whose financials nobody has
  # confirmed. Canceled shows are excluded — there's nothing to enter — and the
  # cutoff is "has it happened yet", not "will it have happened by tomorrow".
  # Course sessions are never shows here: a course's money is its
  # registrations, settled on the course (see courses_awaiting_financials).
  # Excluded by production type, not course_offering_id, which is nulled when
  # an offering is deleted.
  def self.shows_awaiting_financials(productions, as_of: Time.current)
    ids = production_ids_for(productions)
    return Show.none if ids.empty?

    Show.where(production_id: ids, event_type: EventTypes.revenue_event_types)
        .where.not(production_id: Production.courses.where(id: ids).select(:id))
        .where(canceled: false)
        .where("date_and_time <= ?", as_of)
        .where.not(production_id: Production.where(no_revenue: true).select(:id))
        .with_money_of_its_own
        .left_joins(:show_financials)
        .where("show_financials.id IS NULL OR show_financials.data_confirmed = FALSE OR show_financials.data_confirmed IS NULL")
  end

  # Runs of a course whose money hasn't been settled yet: started (a session
  # has happened), took paid registrations, and has no calculated payout. One
  # per run, handled on the course's own financials page. A run with nothing
  # paid in has nothing to settle; draft, cancelled and archived runs never
  # nag.
  def self.courses_awaiting_financials(productions, as_of: Time.current)
    ids = production_ids_for(productions)
    return CourseOffering.none if ids.empty?

    started = Show.where(canceled: false).where("date_and_time <= ?", as_of)
                  .where.not(course_offering_id: nil).select(:course_offering_id)
    paid_in = CourseRegistration.where(status: "confirmed").where("amount_cents > 0").select(:course_offering_id)
    settled = CourseOfferingPayout.where.not(status: "pending").select(:course_offering_id)

    CourseOffering.where(production_id: ids, status: %w[open closed completed])
                  .where(id: started).where(id: paid_in).where.not(id: settled)
  end

  def self.pending_financials_counts_by_production(productions, as_of: Time.current)
    shows = shows_awaiting_financials(productions, as_of: as_of).group("shows.production_id").count
    courses = courses_awaiting_financials(productions, as_of: as_of).group(:production_id).count
    shows.merge(courses) { |_id, a, b| a + b }
  end

  # "Needs financials" as rows to render: shows still owing numbers, and course
  # runs still to settle, newest first. A course row opens the course's own
  # financials page — never a show worksheet. count covers everything; items
  # stops at limit.
  def self.financials_section(productions, limit: nil, as_of: Time.current)
    shows = shows_awaiting_financials(productions, as_of: as_of)
    courses = courses_awaiting_financials(productions, as_of: as_of)

    listed = shows.includes(:production).order(date_and_time: :desc).limit(limit).to_a
    # One look-up for the organizations, so a row's link (its day on Settle up) costs no query.
    organizations = Organization.where(id: listed.filter_map { |show| show.production&.organization_id }.uniq).index_by(&:id)
    show_rows = listed.map do |show|
      { at: show.date_and_time,
        title: "#{show.date_and_time.strftime('%b %-d, %Y')} · #{show.display_name}",
        subtitle: show.production&.name,
        badge: { text: "Needs financials", color: "amber" },
        href: SettleUp.money_entry_href(organizations[show.production.organization_id], show) }
    end

    offerings = courses.includes(:production).to_a
    past = Show.where(course_offering_id: offerings.map(&:id), canceled: false).where("date_and_time <= ?", as_of)
    last_session = past.group(:course_offering_id).maximum(:date_and_time)
    session_counts = past.group(:course_offering_id).count
    course_rows = offerings.map do |offering|
      at = last_session[offering.id] || offering.created_at
      held = session_counts[offering.id].to_i
      { at: at,
        title: "#{at.strftime('%b %-d, %Y')} · #{offering.title}",
        subtitle: "#{held} #{'session'.pluralize(held)} so far · settle it to pay instructors",
        badge: { text: "Course", color: "purple" },
        href: Rails.application.routes.url_helpers.manage_money_production_financials_path(offering.production, course_offering_id: offering.id) }
    end

    rows = (show_rows + course_rows).sort_by { |r| r[:at] }.reverse
    rows = rows.first(limit) if limit
    Section.new(count: shows.count + offerings.size, items: rows)
  end

  # The same question asked of a show that's already loaded — for filtering an
  # in-memory list without a second round trip.
  def self.awaiting_financials?(show, as_of: Time.current)
    return false unless EventTypes.revenue_event_types.include?(show.event_type)
    # A production that takes no money has nothing to enter.
    return false if show.production&.no_revenue? && SettleUp.show_took_nothing?(show)
    return false if show.production&.type_course?
    return false if show.canceled?
    return false if show.date_and_time > as_of
    return false unless show.money_of_its_own?

    !show.show_financials&.data_confirmed?
  end

  # Everything still owed to us, including charges that settle by deduction —
  # for totals, where the money is real even though nobody collects it.
  def self.all_incoming(organization)
    # A settled $0 is nothing owed (ContractPayment#nothing_to_collect?).
    ContractPayment.direction_incoming.status_pending
                   .where.not(amount_tbd: false, amount: 0)
                   .joins(:contract)
                   .where(contracts: { organization_id: organization.id })
  end

  # Money owed to us that somebody actually has to go and collect. Deduction-
  # settled charges net out of the counterparty's payout on their own, so
  # listing them as work inflates the pile with money nobody will ever invoice.
  def self.collectable_incoming(organization)
    all_incoming(organization).where.not(settlement_method: "payout_deduction")
  end

  def self.deduction_settled_incoming(organization)
    all_incoming(organization).where(settlement_method: "payout_deduction")
  end

  def self.production_ids_for(productions)
    case productions
    when ActiveRecord::Relation then productions.pluck(:id)
    else Array(productions).map { |p| p.is_a?(Integer) ? p : p.id }
    end
  end

  # --- The hub's sections --------------------------------------------------

  def initialize(user:, organization:, row_limit: nil)
    @user = user
    @organization = organization
    @row_limit = row_limit
  end

  attr_reader :user, :organization, :row_limit

  def financials
    @financials ||= self.class.financials_section(productions, limit: row_limit)
  end

  # Days to settle (Books V1.3, plan §9.2): the days that are over, had money
  # in them, and nobody has settled. Oldest first; count covers them all.
  def settle_days
    @settle_days ||= Section.new(count: settle_dates.size, items: row_limit == 0 ? [] : SettleUp.to_settle(organization, limit: row_limit))
  end

  # The hub's Days to settle list: today first while it's still going (so the
  # hub never says "Every day is settled" over a night in progress; Tim,
  # 2026-11-13), then the days that are over. settle_days stays the days
  # that are over, which is what the hub's alert and Home count.
  def settle_days_listed
    @settle_days_listed ||= begin
      today = row_limit == 0 ? nil : SettleUp.today_in_progress(organization)
      Section.new(count: settle_days.count.to_i + (today ? 1 : 0), items: [ today ].compact + settle_days.items)
    end
  end

  # The dates of those days alone: Home says how many and links the oldest.
  def settle_dates
    @settle_dates ||= SettleUp.open_dates(organization)
  end

  # Course runs still to settle, apart from the days: a course's money is its
  # registrations, settled on the course's own page.
  def courses
    @courses ||= begin
      section = self.class.financials_section(productions, limit: nil)
      rows = section.items.select { |row| row[:badge][:text] == "Course" }
      Section.new(count: rows.size, items: row_limit ? rows.first(row_limit) : rows)
    end
  end

  # Productions, courses and contracts with money still to move, oldest debt
  # first. Each row carries a per-status breakdown (to pay / in a draft run /
  # in flight / paid) so it answers "what have I done about this?"
  def payouts
    @payouts ||= begin
      items = production_payout_items + course_payout_items + contract_payout_items +
              stipend_payout_items + remittance_payout_items
      items.sort_by! { |i| payout_sort_key(i) }

      columns = [ :to_pay ]
      %i[upcoming in_draft in_flight paid].each do |col|
        columns << col if items.any? { |i| i[:amounts][col].to_f > 0.004 }
      end
      link_production_items!(items, columns)

      totals = Hash.new(0.0)
      items.each { |i| i[:amounts].each { |col, amount| totals[col] += amount.to_f } }

      Section.new(count: items.size,
                  amount: items.sum { |i| i[:amount].to_f },
                  amounts: totals,
                  due_soon_amount: totals[:to_pay],
                  columns: columns,
                  items: row_limit ? items.first(row_limit) : items)
    end
  end

  # Money owed to us that's late or lands inside the horizon. TBD amounts count
  # as rows but contribute nothing to the dollar totals — there's no figure yet.
  # Money owed to you in the next 30 days: contract payments and invoices to
  # anyone, together, by when they are due. Overdue always counts.
  def incoming
    @incoming ||= begin
      horizon = Date.current + INCOMING_HORIZON
      base = self.class.collectable_incoming(organization).where(due_date: ..horizon)
      payments = base.by_due_date.includes(contract: [ :contractor, :production ]).to_a
      invoices = organization.invoices.open.where(due_on: ..horizon).includes(:production, :invoice_lines).to_a
      rows = (payments + invoices).sort_by { |r| [ r.is_a?(Invoice) ? r.due_on : (r.due_date || UNDATED), r.id ] }
      overdue = rows.select(&:overdue?)

      Section.new(count: rows.size,
                  amount: sum_amounts(rows),
                  overdue_count: overdue.size,
                  overdue_amount: sum_amounts(overdue),
                  items: row_limit ? rows.first(row_limit) : rows)
    end
  end

  # Bills to pay (Books V1.3, plan D1): open bills by due date; overdue
  # always counts, and the rest within the horizon.
  def bills
    @bills ||= begin
      rows = organization.bills.open.where(due_on: ..(Date.current + INCOMING_HORIZON)).includes(:production).by_due.to_a
      overdue = rows.select(&:overdue?)
      Section.new(count: rows.size, amount: rows.sum(&:unpaid_cents) / 100.0,
                  overdue_count: overdue.size, overdue_amount: overdue.sum(&:unpaid_cents) / 100.0,
                  items: row_limit ? rows.first(row_limit) : rows)
    end
  end

  def sections = [ financials, payouts, incoming ]

  def any? = sections.any?(&:any?)

  private

  def productions
    @productions ||= user.accessible_productions.to_a
  end

  def sum_amounts(rows)
    rows.sum { |r| r.is_a?(Invoice) ? r.unpaid_cents / 100.0 : (r.amount_tbd? ? 0.0 : r.amount.to_f) }
  end

  # A row with no date sorts to the end rather than to the front.
  UNDATED = Date.new(9999, 1, 1)

  # Strictly oldest first. Sorting by size put a $2,000 payment due in two
  # months above money that went overdue a fortnight ago — backwards for a list
  # of what to chase.
  #
  # Money already in a run sorts on the same footing as money nobody has
  # touched. It isn't paid until it lands, and burying it under the untouched
  # rows is how a stuck run goes unnoticed. Everything leaves this list when
  # it's actually paid, not when it's been dealt with.
  def payout_sort_key(item)
    [ item[:due_on] || UNDATED, -item[:amount].to_f ]
  end

  # --- Payouts, by source --------------------------------------------------

  # Every show with someone still unpaid, across every accessible production,
  # in three queries — not three per production. The old version priced every
  # production with a full FinancialSummaryService pass just to decide whether
  # it belonged in the list at all.
  def awaiting_shows_by_production
    @awaiting_shows_by_production ||= compute_awaiting_shows_by_production
  end

  def compute_awaiting_shows_by_production
    ids = productions.map(&:id)
    return {} if ids.empty?

    unpaid_payout_ids = ShowPayoutLineItem
      .joins(show_payout: :show)
      .where(shows: { production_id: ids })
      .where.not(show_payouts: { calculated_at: nil })
      .unpaid.distinct.pluck(:show_payout_id)
    return {} if unpaid_payout_ids.empty?

    shows = Show.where(id: ShowPayout.where(id: unpaid_payout_ids).select(:show_id))
                .includes(show_payout: { line_items: { payout_contribution: :payout_batch } })
                .order(date_and_time: :desc).to_a
    # A show whose day is in Settle up and not settled yet pays from the day
    # (Tim, 2026-11-04): its lines ride the run when the day settles, so
    # they aren't money to pay by hand. The day is on the to-settle list.
    waiting = SettleUp.awaiting_settlement(organization, shows).map(&:id).to_set
    shows.reject { |s| waiting.include?(s.id) }.group_by(&:production_id)
  end

  def production_payout_items
    by_production = awaiting_shows_by_production
    return [] if by_production.empty?

    productions.filter_map do |production|
      shows = by_production[production.id]
      next if shows.blank?

      # A payout worked out ahead of its show isn't payable until the show's
      # been: that money is upcoming, not to pay.
      breakdowns = shows.map { |s| self.class.payout_breakdown(s.show_payout.line_items, upcoming: self.class.upcoming_show?(s)) }
      amounts = Hash.new(0.0)
      counts = Hash.new(0)
      breakdowns.each do |b|
        b[:amounts].each { |col, v| amounts[col] += v }
        b[:counts].each { |col, v| counts[col] += v }
      end

      # Say what state the money is in, not just that it exists.
      parts = [ "#{shows.size} #{'show'.pluralize(shows.size)}" ]
      parts << "#{counts[:to_pay]} #{'payee'.pluralize(counts[:to_pay])} to pay" if counts[:to_pay].positive?
      parts << "#{counts[:upcoming]} after the show" if counts[:upcoming].positive?
      parts << "#{counts[:in_draft]} in a draft run" if counts[:in_draft].positive?
      parts << "#{counts[:in_flight]} in flight" if counts[:in_flight].positive?
      parts << "#{counts[:paid]} already paid" if counts[:paid].positive?

      { name: production.name, kind: :production,
        amount: amounts[:to_pay] + amounts[:upcoming] + amounts[:in_draft] + amounts[:in_flight],
        amounts: amounts,
        # The show has happened; whatever's untouched is due now.
        due_soon: amounts[:to_pay],
        subtitle: parts.join(" · "),
        # The oldest show still owing somebody — how long this has been waiting.
        due_on: shows.map(&:date_and_time).min&.to_date,
        production: production,
        awaiting_shows: shows }
    end
  end

  def course_payout_items
    # Only the runs with an instructor line still unpaid: a run paid in full
    # has nothing to say here, and after a few years most runs are.
    unpaid = CourseOfferingPayout.where(id: CourseOfferingPayoutLineItem.unpaid.select(:course_offering_payout_id)).select(:course_offering_id)
    offerings = CourseOffering.where(production_id: user.accessible_productions.courses.pluck(:id), id: unpaid).order(:id)
                              .includes(course_offering_payout: { line_items: { payout_contribution: :payout_batch } }).to_a
    return [] if offerings.empty?

    # First session per offering, in one query — the course's own "when", so it
    # sorts against shows and contract due dates rather than falling to the end.
    first_sessions = Show.where(course_offering_id: offerings.map(&:id))
                         .group(:course_offering_id).minimum(:date_and_time)

    offerings.filter_map do |offering|
      # One course can hold many runs — surface each run's own payout.
      # Instructor lines ride the one payout run, and a line only reads paid
      # once that run pays out — so split by run state like show payouts, or
      # money already in flight reads as still to pay.
      payout = offering.course_offering_payout
      next unless payout

      # Nothing is to pay until the run's payout timing says so
      # (CoursePayoutTiming): its sessions have passed, or, paid after each
      # session, it has earned more than its payouts covered. Until then
      # the line is upcoming (Tim, 2026-12-29: a run starting January 17
      # sat in To pay).
      waiting = !CoursePayoutTiming.ready?(offering)
      by_col = payout.line_items.group_by do |li|
        self.class.payout_bucket(li.payout_contribution&.payout_batch, paid: li.paid?, upcoming: waiting)
      end
      amounts = by_col.transform_values { |lis| lis.sum(&:amount_cents) / 100.0 }
      amount = amounts.except(:paid).values.sum
      next unless amount.positive?

      parts = []
      to_pay = by_col[:to_pay]&.size.to_i
      parts << "#{to_pay} instructor #{'payout'.pluralize(to_pay)} to pay" if to_pay.positive?
      later = by_col[:upcoming]&.size.to_i
      parts << [ "#{later} upcoming", ("from #{first_sessions[offering.id].strftime('%b %-d')}" if first_sessions[offering.id]&.future?) ].compact.join(" ") if later.positive?
      parts << "#{by_col[:in_draft].size} in a draft run" if by_col[:in_draft].present?
      parts << "#{by_col[:in_flight].size} in flight" if by_col[:in_flight].present?
      parts << "#{by_col[:paid].size} already paid" if by_col[:paid].present?

      { name: offering.title, kind: :course, amount: amount,
        amounts: amounts,
        # Instructor pay exists once the run's been settled — untouched is due now.
        due_soon: amounts[:to_pay].to_f,
        subtitle: parts.join(" · "),
        due_on: first_sessions[offering.id]&.to_date,
        href: manage_course_offering_payout_path(offering) }
    end
  end

  def contract_payout_items
    items = []
    # Only the contracts with a payment to them still pending: every other
    # one comes to nothing below, and finished contracts pile up.
    owing = ContractPayment.where(direction: "outgoing", status: "pending").select(:contract_id)
    organization.contracts.where(id: owing).order(:id)
                .includes({ contract_payments: [ :show, { payout_contribution: :payout_batch } ] }, :contractor).each do |contract|
      outgoing = contract.contract_payments.select(&:direction_outgoing?)
      pending = outgoing.select(&:status_pending?)

      # What a settlement actually hands over: services they owe us that net
      # out of it (deduct-from-payout charges) come off before any money moves,
      # so a "$70 minus $50 services" settlement is $20 owed here, not $70 —
      # the same number its contract page shows.
      # Every charge netted out of a settlement counts, whether still waiting
      # or already taken out when it joined a run (a run's $345, not $395).
      net_of_deductions = contract.payment_schedule_groups(contract.contract_payments.sort_by(&:due_date))
                                  .to_h { |g| [ g[:payment].id, [ g[:payment].amount.to_f - g[:deductions].sum { |d| d.amount.to_f }, 0.0 ].max ] }
      net = ->(p) { net_of_deductions.fetch(p.id, p.amount.to_f) }

      amount = pending.sum { |p| net.call(p) }
      next unless amount.positive?

      # Contract payments can be staged in payout runs too — split them the
      # same way as show payouts. Untouched money that can't be paid yet is
      # upcoming: a settlement from a show's ticket sales before the show is
      # over (sales so far, ContractPayment#settles_after_show?), or a payment
      # dated past the horizon — a payment for a show next spring is owed,
      # not to pay.
      # A payment for a show whose day is in Settle up and not settled yet
      # isn't due (Tim, 2026-11-12: "it's not real until I settle it"): the
      # day puts it on the run, as it does the show's own payees. Until then
      # it is upcoming, whatever its date says.
      by_col = pending.group_by do |p|
        upcoming = p.settles_after_show? || !due_soon?(p.due_date) || before_its_show?(contract, p) || waits_on_settle_up?(contract, p)
        self.class.payout_bucket(p.payout_contribution&.payout_batch, paid: false, upcoming: upcoming)
      end
      paid_payments = outgoing.select(&:status_paid?)
      amounts = by_col.transform_values { |ps| ps.sum { |p| net.call(p) } }
      amounts[:paid] = paid_payments.sum { |p| net.call(p) }
      due_soon = amounts[:to_pay].to_f

      upcoming = by_col[:upcoming] || []
      current = pending - upcoming
      parts = []
      due = current.filter_map(&:due_date).min
      if current.any?
        parts << "#{current.count} contract #{'payment'.pluralize(current.count)} due"
        if due
          due_label = current.size == 1 ? "due" : "next due"
          parts << (due < Date.current ? "overdue since #{due.strftime('%b %-d')}" : "#{due_label} #{due.strftime('%b %-d')}")
        end
      end
      if upcoming.any?
        next_up = upcoming.filter_map { |p| p.show&.date_and_time&.to_date || p.due_date }.min
        parts << [ "#{upcoming.count} upcoming", ("from #{next_up.strftime('%b %-d')}" if next_up) ].compact.join(" ")
      end
      due ||= upcoming.filter_map(&:due_date).min
      parts << "#{by_col[:in_draft].size} in a draft run" if by_col[:in_draft].present?
      parts << "#{by_col[:in_flight].size} in flight" if by_col[:in_flight].present?
      parts << "#{paid_payments.count} already paid" if paid_payments.any?

      items << { name: contract.contractor_name, kind: :contract, amount: amount,
                 amounts: amounts,
                 due_soon: due_soon,
                 subtitle: parts.join(" · "),
                 # The soonest thing owed, which is what the subtitle already says.
                 due_on: due,
                 href: manage_contract_path(contract) }
    end
    items
  end

  # Stipends (Tim, 2026-12-11), one row per stipend, on its pay day: a
  # payment whose day has come and that could go on a run is to pay. One
  # still waiting on its report, or on approving it, can't be paid yet, so
  # it is upcoming with the next one within the week, and its row says what
  # it waits on (Tim: "she hasn't submitted the report yet, so it shouldn't
  # be money to pay yet").
  # Paid ones show for a month after their day. Hidden while stipends are off.
  def stipend_payout_items
    return [] unless organization.stipends_enabled?

    today = Date.current
    payments = StipendPayment.pay.where(organization: organization, status: %w[upcoming paid_offline])
                             .where(pay_on: (today - 31)..(today + DUE_SOON_HORIZON))
                             .includes(:person, { stipend: :organization }, payout_contribution: :payout_batch).to_a
    payments.group_by(&:stipend).filter_map do |stipend, rows|
      by_col = rows.group_by do |p|
        self.class.payout_bucket(p.batch, paid: p.paid?, upcoming: p.pay_on > today || !p.ready_for_run?(today))
      end
      amounts = by_col.transform_values { |ps| ps.sum { |p| p.amount_cents / 100.0 } }
      unpaid = rows.reject(&:paid?)
      next if unpaid.empty?

      parts = [ stipend.title ]
      waiting = unpaid.select { |p| p.state(today).in?(%i[waiting_on_report waiting_on_approval requested]) && p.pay_on <= today }
      parts << waiting.map(&:state_words).uniq.to_sentence if waiting.any?
      nxt = unpaid.reject(&:on_run?).min_by(&:pay_on)
      parts << "pay day #{nxt.pay_on.strftime('%b %-d')}" if nxt
      parts << "on a draft run" if by_col[:in_draft].present?
      { name: stipend.person.name, kind: :stipend, amount: unpaid.sum { |p| p.amount_cents / 100.0 },
        amounts: amounts, due_soon: amounts[:to_pay].to_f, subtitle: parts.join(" · "),
        due_on: unpaid.map(&:pay_on).min, href: manage_staffing_stipend_path(stipend) }
    end
  end

  # Money already collected FOR the org: a contract payment that arrived
  # through CocoScout's rail sits in our balance until the remittance run
  # transfers it on to the org's own bank. That's money awaiting a payout just
  # like a show's payees — it only points the other way — so it belongs in the
  # same list. Amounts are net of Stripe's processing fee (what the org is
  # actually owed).
  def remittance_payout_items
    payments = ContractPayment.direction_incoming.status_paid
                              .where.not(stripe_checkout_session_id: nil)
                              .joins(:contract)
                              .where(contracts: { organization_id: organization.id })
                              .includes({ payout_contribution: [ :payout_batch, :payout_batch_item ] }, :contract)
                              .to_a
    # An organization that pools keeps collected money in its CocoScout
    # balance; it isn't awaiting any payout. One that was remitted before the
    # organization pooled still shows until its run finishes.
    payments.reject! { |p| p.payout_contribution.nil? } if CocoScoutBalance.pooled?(organization)
    return [] if payments.empty?

    by_col = payments.group_by do |p|
      self.class.payout_bucket(p.payout_contribution&.payout_batch,
                               paid: p.payout_contribution&.payout_batch_item&.paid? || false)
    end
    amounts = by_col.transform_values { |ps| ps.sum(&:remittable_cents) / 100.0 }
    unpaid = amounts.except(:paid).values.sum
    return [] unless unpaid.positive?

    unremitted = by_col[:to_pay] || []
    unpaid_payments = payments.reject { |p| p.remittance_stage == :paid }
    payers = unpaid_payments.map { |p| p.contract.contractor_name.presence }.compact.uniq
    parts = [ [ "#{unpaid_payments.size} contract #{'payment'.pluralize(unpaid_payments.size)} collected for you",
                ("from #{payers.to_sentence}" if payers.any? && payers.size <= 2) ].compact.join(" ") ]
    if unremitted.any? && !organization.can_receive_payouts?
      parts << "connect a bank to receive it"
    elsif by_col[:in_draft].present?
      parts << "pay out the run to send it to your bank"
    elsif by_col[:in_flight].present?
      parts << "on its way to your bank"
    end

    # Land where the money actually is: the run once one holds it, the single
    # payment's own page, or the received book when several are waiting.
    staged = (by_col[:in_draft] || []) + (by_col[:in_flight] || [])
    href = if staged.any?
      manage_payout_batch_path(staged.first.payout_contribution.payout_batch)
    elsif unpaid_payments.size == 1
      manage_money_incoming_payment_path(unpaid_payments.first)
    else
      manage_money_incoming_received_path
    end

    [ { name: organization.name, kind: :remittance, amount: unpaid,
        amounts: amounts,
        # Collected money is due the moment it lands — never "later".
        due_soon: unpaid,
        subtitle: parts.join(" · "),
        due_on: payments.filter_map(&:paid_date).min,
        href: href } ]
  end

  # Is this payment for a show (or a week or month of shows) on a day Settle
  # up hasn't settled? One already on a run is past that question.
  def waits_on_settle_up?(contract, payment)
    return false if payment.payout_contribution

    shows = shows_paid_for(contract, payment)
    shows.any? && SettleUp.awaiting_settlement(organization, shows).any?
  end

  # A payment for a show that hasn't happened isn't to pay, though its date
  # is this week (Tim, 2026-12-29: two New Year's Eve acts' $100 sat in To
  # pay two days before the show).
  def before_its_show?(contract, payment)
    return false if payment.payout_contribution

    # One due before its show's day (a deposit) is to pay on its date.
    shows_paid_for(contract, payment).any? do |show|
      self.class.upcoming_show?(show) && (payment.due_date.nil? || payment.due_date >= SettlementDay.day_for(organization, show.date_and_time))
    end
  end

  # The shows a payment is for: its own, the ones its week or month covers,
  # or, for a payment with no show of its own (a flat fee), the contract's
  # shows on the day it is due.
  def shows_paid_for(contract, payment)
    return contract.settlement_shows_for(payment) if contract.period_settlement?(payment)
    return [ payment.show ] if payment.show
    return [] unless payment.due_date

    contract.money_shows.select { |show| show.date_and_time && SettlementDay.day_for(organization, show.date_and_time) == payment.due_date }
  end

  # A dateless payment is due now — better to headline it than to hide it.
  def due_soon?(due_date)
    due_date.nil? || due_date <= Date.current + DUE_SOON_HORIZON
  end

  # Production rows link once the column set is known — the accordion carries it
  # in the URL so its inline show rows line up with the grid. Go straight to the
  # payout needing attention: one awaiting show links to it, several open an
  # accordion.
  def link_production_items!(items, columns)
    cols_param = columns.join(",")
    items.each do |item|
      shows = item.delete(:awaiting_shows) || next
      production = item.delete(:production)
      if shows.size == 1
        item[:href] = manage_money_show_payout_path(shows.first)
      else
        item[:expand_src] = manage_money_production_payout_events_path(production, awaiting: 1, cols: cols_param)
        item[:expand_id] = "awaiting-events-#{production.id}"
      end
    end
  end

  # --- Bucketing (one implementation, used by the grid helper too) ----------

  # Which column a piece of money belongs in: nobody's touched it, it's staged
  # in an unsubmitted run, it's in a submitted one, or it's out the door.
  # Untouched money that can't be paid yet (upcoming: its show hasn't
  # happened, or its date is past the horizon) is :upcoming, not :to_pay.
  def self.payout_bucket(batch, paid:, upcoming: false)
    return :paid if paid
    return (upcoming ? :upcoming : :to_pay) if batch.nil?

    if batch.status == "draft"
      :in_draft
    elsif PayoutBatchService::UNSETTLED_BATCH_STATUSES.include?(batch.status)
      :in_flight
    else
      :to_pay
    end
  end

  # A show that hasn't started yet: whatever its payout says, it isn't owed.
  def self.upcoming_show?(show)
    show.date_and_time.present? && show.date_and_time > Time.current
  end

  # Splits show-payout line items into the buckets.
  # { amounts: {col => Float}, counts: {col => Integer} } — amounts are the
  # payees' nets, counts are people. upcoming: the show hasn't happened yet.
  def self.payout_breakdown(line_items, upcoming: false)
    amounts = Hash.new(0.0)
    counts = Hash.new(0)
    line_items.each do |item|
      next if item.removed? # nobody's money: not "to pay", and not "already paid" either

      col = payout_bucket(item.payout_contribution&.payout_batch, paid: item.paid?, upcoming: upcoming)
      amounts[col] += item.net_amount.to_f
      counts[col] += 1
    end
    { amounts: amounts, counts: counts }
  end
end
