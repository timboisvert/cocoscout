# frozen_string_literal: true

require "csv"

module Manage
  # Money → Books → For your board and your tax return (1.6, Nonprofits):
  # the board packet (BoardPacket: one PDF of the pages a board reads each
  # month, downloaded or emailed to the people with the Board member role)
  # and the Form 990 summary (Form990Summary: which return the year's
  # receipts point to, and its numbers in the form's order). Only a
  # nonprofit has the page. Books access, by the grid; choosing the pages
  # and emailing the packet need manage.
  class BoardPacketsController < Manage::ManageController
    include BooksCategoriesGate

    before_action :require_nonprofit
    before_action :require_change!, only: %i[choose deliver]
    before_action :set_month, only: %i[show packet deliver choose]

    def show
      @packet = BoardPacket.new(Current.organization, @month)
      @board = BoardPacket.board(Current.organization)
      @summary = Form990Summary.new(Current.organization, year: Form990Summary.year_from(Current.organization, params[:year]))
      @years = Form990Summary.years(Current.organization)
    end

    # The ticked pages, kept for next month.
    def choose
      BoardPacket.choose!(Current.organization, params[:pages])
      redirect_to manage_money_board_path(month: month_param), notice: "Saved. The packet has #{helpers.pluralize(BoardPacket.chosen(Current.organization).size, 'page')}."
    end

    def packet
      packet = BoardPacket.new(Current.organization, @month)
      send_data BoardPacketPdf.new(packet).render, filename: packet.filename, type: "application/pdf", disposition: (params[:download] == "1" ? "attachment" : "inline")
    end

    def deliver
      board = BoardPacket.board(Current.organization)
      return redirect_to(manage_money_board_path(month: month_param), alert: "Nobody has the Board member role yet. It is given in Organization settings, under People.") if board.empty?
      return redirect_to(manage_money_board_path(month: month_param), alert: "No pages are ticked, so there is nothing to send.") if BoardPacket.chosen(Current.organization).empty?

      BoardPacketJob.perform_later(Current.organization.id, @month.iso8601, Current.user.id)
      redirect_to manage_money_board_path(month: month_param), notice: "#{@month.strftime('%B %Y')}'s packet is on its way to #{helpers.pluralize(board.size, 'person')} with the Board member role."
    end

    # One part of the Form 990 summary, in the form's order.
    def part
      @summary = Form990Summary.new(Current.organization, year: Form990Summary.year_from(Current.organization, params[:year]))
      @part = params[:part].to_sym
      @lines = @summary.part(@part)
      respond_to do |format|
        format.html
        format.csv do
          rows = [ [ "#{Current.organization.name}: #{Form990Summary::PARTS.fetch(@part)}", @summary.year_name ], [] ] +
                 @lines.map { |line| [ line.number, line.label, (format("%.2f", line.start_cents / 100.0) if line.start_cents), format("%.2f", line.cents / 100.0) ].compact }
          send_data CSV.generate { |csv| rows.each { |row| csv << row } }, filename: "form-990-part-#{@part}-#{@summary.key}.csv", type: "text/csv"
        end
      end
    end

    private

    def require_nonprofit
      return if Current.organization.nonprofit_status.nonprofit?

      redirect_to manage_money_books_path, alert: "This is for a nonprofit. Organization settings, under Nonprofit, is where that is answered."
    end

    def require_change!
      return if OrganizationAccess.allows?(Current.user, Current.organization, :books, :manage)

      redirect_to manage_money_board_path, alert: "You can read the packet but not change or send it."
    end

    def set_month
      @month = BoardPacket.month_from(Current.organization, params[:month])
    end

    def month_param = (@month.strftime("%Y-%m") unless @month == BoardPacket.default_month)
  end
end
