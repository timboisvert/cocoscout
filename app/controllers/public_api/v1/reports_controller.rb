# frozen_string_literal: true

module PublicApi
  module V1
    # Reports, as Ticketing → Reports has them (TicketSalesReport): the same
    # numbers, meaning what they mean there.
    class ReportsController < BaseController
      MAX_DAYS = 366

      # GET /v1/reports/ticket_sales?from=&to=&basis=sale|event&group_by=day|week|month&production_id=
      # With no dates, this month so far.
      def ticket_sales
        from = (time_param(:from) || Time.current.beginning_of_month).to_date
        to = (time_param(:to) || Time.current).to_date
        raise Error.new("bad_parameter", "to must be on or after from.", status: :bad_request) if to < from
        raise Error.new("bad_parameter", "A report covers up to #{MAX_DAYS} days. Ask for a shorter stretch.", status: :bad_request) if (to - from).to_i >= MAX_DAYS

        basis = params[:basis].presence || "sale"
        raise Error.new("bad_parameter", "basis is sale or event.", status: :bad_request) unless TicketSalesReport::BASES.include?(basis)

        grain = params[:group_by].presence || "day"
        raise Error.new("bad_parameter", "group_by is day, week, or month.", status: :bad_request) unless TicketSalesReport::GRAINS.include?(grain)

        production_ids = params[:production_id].present? ? [ current_organization.productions.find(params[:production_id]).id ] : nil
        report = TicketSalesReport.new(current_organization, from: from, to: to, basis: basis, production_ids: production_ids)
        render_one({
          from: from.iso8601, to: to.iso8601, basis: basis, group_by: grain,
          summary: summary(report.summary),
          by_show: report.by_show.map { |row| show_row(row) },
          by_date: report.by_date(grain).map { |row| date_row(row) },
          by_ticket_type: report.by_type.map { |row| { name: row.name, tickets: row.tickets, gross_cents: row.gross_cents } },
          by_channel: report.by_channel.map { |row| { channel: row.channel, orders: row.orders, tickets: row.tickets, gross_cents: row.gross_cents } }
        })
      end

      private

      def summary(s)
        { tickets: s.tickets, comps: s.comps, orders: s.orders, gross_cents: s.gross_cents, products_cents: s.product_cents, tax_cents: s.tax_cents,
          cocoscout_fee_cents: s.platform_fee_cents, card_fee_cents: s.processing_cents, fees_paid_by_buyers_cents: s.buyer_fee_cents,
          refunded_cents: s.refunded_cents, net_cents: s.net_cents, sold_elsewhere: s.outside, sold_elsewhere_cents: s.outside_cents }
      end

      def show_row(row)
        show = row.listing.show
        { show_id: show.id, production: { id: show.production_id, name: show.production&.name }, starts_at: show.date_and_time&.iso8601,
          tickets: row.tickets, comps: row.comps, sold_elsewhere: row.outside, gross_cents: row.gross_cents, sold_elsewhere_cents: row.outside_cents,
          products_cents: row.product_cents, refunded_cents: row.refunded_cents, net_cents: row.net_cents }
      end

      def date_row(row)
        { from: row.from.iso8601, to: row.to.iso8601, orders: row.orders, tickets: row.tickets, comps: row.comps, gross_cents: row.gross_cents,
          products_cents: row.product_cents, tax_cents: row.tax_cents, fee_cents: row.fee_cents, refunded_cents: row.refunded_cents, net_cents: row.net_cents }
      end
    end
  end
end
