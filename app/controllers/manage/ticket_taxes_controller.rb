# frozen_string_literal: true

module Manage
  # Money → Taxes → Sales tax (Tim, 2026-11-28). The organization enters
  # where each tax is paid once (SalesTaxSchedule), and the page runs the
  # returns from that (SalesTaxReturns): which are due, a walk-through for
  # each, marking it paid (SalesTaxRemittance, which stops its tax being set
  # aside), and the record afterwards. A tax with nothing entered works as it
  # always did: the months, and Mark paid. CocoScout never decides which
  # taxes apply, and it doesn't file or pay for anyone.
  class TicketTaxesController < Manage::TicketingBaseController
    before_action :set_returns, except: %i[tickets answer_tickets exempt_scope]
    before_action :require_nonprofit, only: %i[tickets answer_tickets exempt_scope]
    before_action :set_return, only: %i[tax_return pay_return unpay_return]

    def show
      @year = chosen_year
      @basis = TicketTaxReport::BASES.include?(params[:basis]) ? params[:basis] : "sale"

      respond_to do |format|
        format.html do
          @taxes = @returns.taxes
          @to_file = @returns.to_file
          @upcoming = @returns.upcoming
          @months = @returns.months_of(@year, basis: @basis)
          @years = (@returns.first_year..Date.current.year).to_a.reverse
          @remittances = Current.organization.sales_tax_remittances.order(paid_on: :desc, id: :desc).to_a
          @paid_in_year_cents = @remittances.select { |r| r.paid_on.year == @year }.sum(&:amount_cents)
          @unpaid = @returns.all.select { |r| r.period_start.year == @year && !r.paid? }
          @set_aside_cents = SalesTaxSetAside.cents(Current.organization)
          @cash_cents = @returns.cash_cents_in(@year, basis: @basis)
          @outside_sources_unset = Current.organization.ticket_sources.hand_made.active.where(tax_handling: "none").exists?
        end
        format.csv do
          from, to, label = csv_range
          report = TicketTaxReport.new(Current.organization, from: from, to: to, basis: @basis, kind: params[:kind])
          send_data report.to_csv, type: "text/csv", filename: "taxes-collected-#{report.kind}-#{label}-by-#{report.basis}-date.csv"
        end
      end
    end

    # Sales tax on your tickets (1.6, Nonprofits): one question for the
    # whole box office, with the certificate read from Organization
    # settings (TicketTaxExemption). A nonprofit's only.
    def tickets
      @exemption = TicketTaxExemption.new(Current.organization)
      @status = Current.organization.nonprofit_status
      @tax = TicketTaxSetting.current(Current.organization)
    end

    def answer_tickets
      exemption = TicketTaxExemption.new(Current.organization)
      exemption.answer!(params[:answer].to_s, reason: TicketTaxExemption.reason_from(params[:reason], params[:other_reason]))
      case exemption.answer
      when "all" then redirect_to manage_ticket_tax_exemption_path, notice: "Saved. No sales tax is charged on your tickets, at checkout or while you work the door."
      when "some" then redirect_to manage_ticket_tax_exemption_path, notice: "Saved. A production or a date says it is exempt in its ticketing settings, under Fees and taxes."
      else
        set = TicketTaxSetting.current(Current.organization).set?
        redirect_to (set ? manage_ticket_tax_exemption_path : manage_ticketing_settings_section_path(section: "tax", anchor: "tax-on-tickets")),
                    notice: (set ? "Saved. Sales tax is collected on your tickets." : "Saved. Enter the tax you collect under Tax on tickets.")
      end
    rescue TicketTaxExemption::Error, ActiveRecord::RecordInvalid => e
      redirect_to manage_ticket_tax_exemption_path, alert: e.message
    end

    # One production or one date, from its own Fees and taxes.
    def exempt_scope
      scope = params[:scope_type] == "TicketListing" ? Current.organization.ticket_listings.find(params[:scope_id]) : Current.organization.productions.find(params[:scope_id])
      back = scope.is_a?(TicketListing) ? manage_edit_ticket_listing_path(scope, section: "fees") : manage_edit_production_ticketing_path(scope, section: "fees")
      exempt = params[:exempt] == "1"
      TicketTaxExemption.new(Current.organization).set!(scope, exempt: exempt, reason: TicketTaxExemption.reason_from(params[:reason], params[:other_reason]))
      what = scope.is_a?(TicketListing) ? "this date" : scope.name
      redirect_to back, notice: (exempt ? "Saved. Tickets for #{what} are exempt from sales tax." : "Saved. Sales tax is collected on tickets for #{what}, as your box office sets it.")
    rescue TicketTaxExemption::Error, ActiveRecord::RecordInvalid => e
      redirect_to back || manage_ticket_tax_exemption_path, alert: e.message
    end

    # "Mark paid" on a month, for a tax with no schedule entered: one tax,
    # one period, paid to the government. Its tax stops being set aside.
    def mark_paid
      attrs = params.require(:remittance).permit(:tax_name, :rate_bps, :basis, :period_start, :period_end, :amount, :paid_on, :reference)
      return redirect_to(back_to_page, alert: "That isn't one of your taxes.") unless @returns.tax(attrs[:tax_name])

      remittance = Current.organization.sales_tax_remittances.create!(
        tax_name: attrs[:tax_name], rate_bps: attrs[:rate_bps].to_i, basis: attrs[:basis],
        period_start: attrs[:period_start], period_end: attrs[:period_end],
        amount_cents: cents_from(attrs[:amount]),
        paid_on: attrs[:paid_on].presence || Date.current, reference: attrs[:reference].presence, recorded_by: Current.user
      )
      redirect_to back_to_page, notice: "#{remittance.tax_name} for #{period_words(remittance)} marked paid. " \
                                        "Its tax is no longer set aside."
    rescue ActiveRecord::RecordInvalid, ArgumentError => e
      redirect_to back_to_page, alert: e.message
    end

    # Undo a "Mark paid" made by mistake: the tax is set aside again.
    def unmark_paid
      remittance = Current.organization.sales_tax_remittances.find(params[:id])
      remittance.destroy!
      redirect_to back_to_page, notice: "#{remittance.tax_name} for #{period_words(remittance)} is no longer marked paid."
    end

    # One return's walk-through: check the numbers, file with the agency,
    # pay, and record it here.
    def tax_return
      @set_aside_for_period_cents = set_aside_for(@return)
      @next_return = @returns.following(@return)
      @released_cents = flash[:sales_tax_released_cents].to_i
    end

    # The walk-through's last step: the return is marked paid, with what was
    # paid, when, and the agency's confirmation number.
    def pay_return
      return redirect_to(return_page, alert: "#{@return.tax_name} for #{@return.period_label} is already marked paid.") if @return.paid?
      return redirect_to(return_page, alert: "#{@return.period_label} isn't over yet, so its return can't be marked paid.") if @return.upcoming?

      attrs = params.fetch(:payment, {}).permit(:amount, :paid_on, :reference)
      paid_on = attrs[:paid_on].present? ? Date.iso8601(attrs[:paid_on]) : Date.current
      result = SalesTaxReturnPayment.record!(organization: Current.organization, the_return: @return, amount_cents: cents_from(attrs[:amount]),
                                             paid_on: paid_on, reference: attrs[:reference], by: Current.user)
      flash[:sales_tax_released_cents] = result.released_cents if result.released_cents.positive?
      redirect_to return_page, notice: "#{@return.tax_name} for #{@return.period_label} is marked paid."
    rescue ActiveRecord::RecordInvalid, ArgumentError, Date::Error
      redirect_to return_page, alert: "Enter the amount you paid, like 533.66, and the day you paid it."
    end

    # Undo: the return goes back to unpaid, and its tax is set aside again.
    def unpay_return
      if @return.own_remittances.empty?
        return redirect_to(return_page, alert: "#{@return.period_label} was marked paid as part of a longer period. Undo that payment under Returns you have filed.")
      end

      SalesTaxReturnPayment.undo!(@return)
      redirect_to return_page, notice: "#{@return.tax_name} for #{@return.period_label} is no longer marked paid."
    end

    # Where a tax is paid, entered or changed in its modal.
    def save_schedule
      attrs = params.require(:schedule).permit(:tax_name, :agency_name, :filing_url, :account_number, :frequency, :due_day, :basis,
                                               :includes_register, :remind, :reminder_days_before)
      tax = @returns.tax(attrs[:tax_name])
      return redirect_to(back_to_page, alert: "That isn't one of your taxes.") unless tax

      schedule = Current.organization.sales_tax_schedules.find_or_initialize_by(tax_name: tax.name)
      schedule.assign_attributes(
        agency_name: attrs[:agency_name], filing_url: attrs[:filing_url], account_number: attrs[:account_number],
        frequency: attrs[:frequency], due_day: attrs[:due_day], basis: attrs[:basis].presence || schedule.basis,
        includes_register: attrs[:includes_register] == "1",
        reminder_days_before: attrs[:remind] == "1" ? (attrs[:reminder_days_before].presence || SalesTaxSchedule::DEFAULT_REMINDER_DAYS) : nil
      )
      if schedule.save
        redirect_to back_to_page, notice: "Saved where #{tax.name} is paid."
      else
        redirect_to back_to_page, alert: "Couldn't save that: #{schedule.errors.full_messages.to_sentence}."
      end
    end

    # What was entered about a tax is removed. Its returns stop having due
    # dates and reminders; nothing marked paid changes.
    def destroy_schedule
      schedule = Current.organization.sales_tax_schedules.find(params[:id])
      schedule.destroy!
      redirect_to back_to_page, notice: "Removed where #{schedule.tax_name} is paid."
    end

    private

    def require_nonprofit
      redirect_to manage_ticket_taxes_path unless Current.organization.nonprofit_status.nonprofit?
    end

    def set_returns
      @returns = SalesTaxReturns.new(Current.organization)
    end

    # The return an address names, only when its tax is one of this
    # organization's and the period is one of that tax's.
    def set_return
      @return = @returns.find(params[:tax], params[:period])
      redirect_to(back_to_page, alert: "That return isn't one of yours.") unless @return
    end

    def return_page
      manage_ticket_tax_return_path(period: @return.period_key, tax: @return.tax_name)
    end

    # The year the page shows. An older link's period ("2026-10") still
    # lands on its year.
    def chosen_year
      year = (params[:year].presence || params[:period].to_s[/\A\d{4}/]).to_i
      year.between?(2020, Date.current.year) ? year : Date.current.year
    end

    # The CSV covers the year, or one month or quarter when an older link
    # names it. [from, to, label]
    def csv_range
      period = SalesTaxPeriod.parse(params[:period], "monthly") || SalesTaxPeriod.parse(params[:period], "quarterly")
      return [ period.from, period.to, period.key ] if period

      [ Date.new(@year, 1, 1), Date.new(@year, 12, 31), @year.to_s ]
    end

    def back_to_page
      manage_ticket_taxes_path(params.permit(:year, :basis).to_h.compact_blank)
    end

    def period_words(remittance)
      helpers.sales_tax_period_label(remittance.period_start, remittance.period_end)
    end

    # "$1,234.56" or "1234" → cents. Anything that isn't an amount raises.
    def cents_from(value)
      amount = BigDecimal(value.to_s.delete("$, ").presence || "0")
      raise ArgumentError, "Enter an amount like 533.66." if amount.negative?

      (amount * 100).round.to_i
    end

    # What is set aside for a return's period today, when its sales are
    # counted by the day they sold (the months the set-aside goes by).
    def set_aside_for(the_return)
      return 0 unless the_return.tax.basis == "sale" && the_return.lines.any?(&:rated?)
      # The set-aside is counted by month across every tax, so the figure is
      # only this return's when it is the one tax CocoScout collects.
      return 0 unless @returns.taxes.one? { |tax| !tax.register_only? }

      SalesTaxSetAside.by_month(Current.organization).sum { |month, cents| the_return.period.cover?(month) ? cents : 0 }
    end

    # Money → Taxes for someone who can open it, else Ticketing, where the
    # page used to live.
    def sales_tax_breadcrumbs
      if OrganizationAccess.allows?(Current.user, Current.organization, :books)
        [ [ "Money", manage_money_index_path ], [ "Taxes", manage_money_taxes_path ] ]
      else
        [ [ "Ticketing", manage_ticketing_path ] ]
      end
    end
    helper_method :sales_tax_breadcrumbs
  end
end
