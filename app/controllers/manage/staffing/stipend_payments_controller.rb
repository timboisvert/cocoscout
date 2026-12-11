# frozen_string_literal: true

module Manage
  module Staffing
    # One stipend payment: approve its report (it joins the payout run then,
    # when its day has come), send the report back, skip it, mark it paid
    # another way, undo either, or change its amount. Only a payment not on a
    # payout run changes here; one on a draft run comes off from the run.
    class StipendPaymentsController < Manage::ManageController
      before_action :ensure_owner_or_manager_only
      before_action :set_payment

      def approve
        return back_with(alert: "There's no report to approve yet.") unless @payment.waits_on_approval?

        @payment.update!(approved_at: Time.current, approved_by: Current.user, returned_at: nil)
        added = @payment.pay_on <= Date.current ? StipendRun.add!([ @payment ], created_by: Current.user) : []
        notice = if added.any?
          "Approved. #{@payment.person.name}'s #{@payment.period_words} payment is on the payout run."
        else
          "Approved. It joins the payout run on #{@payment.pay_on.strftime('%B %-d')}."
        end
        back_with(notice: notice)
      end

      def send_back
        return back_with(alert: "There's no report to send back.") unless @payment.reported_at && @payment.adjustable?

        @payment.update!(reported_at: nil, approved_at: nil, approved_by: nil, returned_at: Time.current, return_note: params[:return_note].presence)
        StipendNotices.report_returned(@payment)
        back_with(notice: "Sent back to #{@payment.person.name}, with your note. The payment waits for the report.")
      end

      def skip
        return paid_offline if params[:settle] == "paid_offline"
        return back_with(alert: "Only a payment not on a payout run can be skipped.") unless @payment.adjustable?

        @payment.update!(status: "skipped", note: params[:note].presence, settled_at: Time.current, settled_by: Current.user)
        back_with(notice: "Skipped the #{@payment.period_words} payment. Nothing is paid for it.")
      end

      def paid_offline
        return back_with(alert: "Only a payment not on a payout run can be marked paid another way.") unless @payment.adjustable?

        @payment.update!(status: "paid_offline", note: params[:note].presence, settled_at: Time.current, settled_by: Current.user)
        back_with(notice: "Marked the #{@payment.period_words} payment paid another way.")
      end

      def restore
        return back_with(alert: "That payment is already waiting.") if @payment.status == "upcoming"

        @payment.update!(status: "upcoming", note: nil, settled_at: nil, settled_by: nil)
        back_with(notice: "The #{@payment.period_words} payment is waiting again.")
      end

      def change_amount
        return back_with(alert: "Only a payment not on a payout run can change.") unless @payment.adjustable?

        text = params[:amount].to_s.gsub(/[^0-9.]/, "")
        cents = text.present? ? (BigDecimal(text) * 100).round.to_i : nil
        return back_with(alert: "Enter the amount.") unless cents&.positive?

        @payment.update!(amount_cents: cents, amount_set_by_hand: true, note: params[:note].presence || @payment.note)
        back_with(notice: "The #{@payment.period_words} payment is #{helpers.stipend_money(cents)}.")
      end

      private

      def set_payment
        @payment = StipendPayment.where(organization: Current.organization).find(params[:id])
      end

      def back_with(**flash)
        back = params[:return_to].to_s
        back = manage_staffing_stipend_path(@payment.stipend) unless back.start_with?("/") && !back.start_with?("//")
        redirect_to back, **flash
      end
    end
  end
end
