# frozen_string_literal: true

require "csv"

module Superadmin
  # Sales, Commission: what a rep has earned, month by month. Marking a
  # month as paid keeps a record and moves no money.
  class SalesCommissionController < SalesController
    Line = Data.define(:name, :kind, :units, :percent, :fee_cents, :commission_cents)

    before_action :set_rep

    def show
      return unless @rep

      CommissionMonth.close_due!(@rep)
      @closed = @rep.commission_months.newest.to_a
      @now_month = CommissionMonth.counting_month(@rep, Date.current)
      totals = @rep.commission_entries.group(:month).sum(:commission_cents)
      @open_months = totals.keys.reject { |month| @closed.any? { |one| one.month == month } }.sort.reverse
      @open_cents = totals.slice(*@open_months)
      @total_cents = totals.values.sum
      @organizations = @rep.commission_entries.group(:month).distinct.count(:organization_name)
      @refunds = @rep.commission_entries.where(kind: "refund").group(:month).count
      @month = day_from("#{params[:month]}-01") || @closed.find(&:ready?)&.month || @open_months.first || @closed.first&.month || @now_month
      @lines = lines_for(@rep.commission_entries.for_month(@month))
      respond_to do |format|
        format.html
        format.csv { send_data csv, filename: "commission-#{@rep.name.parameterize}-#{Date.current.iso8601}.csv", type: "text/csv" }
      end
    end

    def paid
      month = CommissionMonth.find(params[:id])
      on = day_from(params[:paid_on])
      return redirect_to(superadmin_sales_commission_path, alert: "Choose the date it was paid.", status: :see_other) if on.nil?

      month.mark_paid!(on: on, how: params[:paid_how].presence_in(CommissionMonth::PAID_HOW.keys) || "other", note: params[:note], by: Current.user)
      redirect_to superadmin_sales_commission_path(rep: month.sales_rep_id), notice: "#{month.month.strftime('%B %Y')} is marked as paid.", status: :see_other
    end

    private

    def set_rep
      @reps = SalesRep.order(:id).to_a
      @rep = @reps.find { |rep| rep.id == params[:rep].to_i } || sales_rep || @reps.first
    end

    # One line for each organization, what it was, and the rate.
    def lines_for(entries)
      entries.group_by { |entry| [ entry.organization_name, entry.kind, entry.percent ] }.map do |(name, kind, percent), rows|
        Line.new(name: name, kind: kind, units: rows.sum(&:units).abs, percent: percent, fee_cents: rows.sum(&:fee_cents), commission_cents: rows.sum(&:commission_cents))
      end.sort_by { |line| [ line.name.downcase, CommissionEntry::KINDS.keys.index(line.kind), -line.percent ] }
    end

    # A name that starts like a formula stays words in a spreadsheet.
    def safe(name) = name.match?(/\A[=+\-@\t\r]/) ? "'#{name}" : name

    def csv
      paid = @closed.index_by(&:month)
      CSV.generate do |rows|
        rows << [ "Month", "Date", "Organization", "What", "Count", "Our fee", "Rate", "Commission", "Month paid on" ]
        @rep.commission_entries.order(:month, :earned_at, :id).each do |entry|
          rows << [ entry.month.strftime("%B %Y"), entry.earned_at.to_date.iso8601, safe(entry.organization_name), CommissionEntry::KINDS[entry.kind], entry.units,
                    format("%.2f", entry.fee_cents / 100.0), "#{entry.percent}%", format("%.2f", entry.commission_cents / 100.0), paid[entry.month]&.paid_on&.iso8601 ]
        end
      end
    end
  end
end
