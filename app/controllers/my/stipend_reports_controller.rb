# frozen_string_literal: true

module My
  # A stipend's report (Tim, 2026-12-11): what the person did in the period,
  # and their hours when the stipend asks for them, sent from My Payments.
  # It can change until a manager approves it. Only the person's own.
  class StipendReportsController < ApplicationController
    before_action :require_user
    before_action :set_payment

    def edit; end

    def update
      unless @payment.report_open?
        return redirect_to my_payments_path, notice: "That report is already approved."
      end

      note = params[:report_note].to_s.strip
      hours = params[:report_hours].to_s.strip
      errors = []
      errors << "Write what you did in #{@payment.period_words}." if note.blank?
      if @payment.stipend.report == "hours" && (hours.blank? || hours.to_d <= 0)
        errors << "Enter your hours."
      end
      if errors.any?
        flash.now[:alert] = errors.join(" ")
        return render :edit, status: :unprocessable_content
      end

      first_time = @payment.reported_at.nil?
      @payment.update!(report_note: note, report_hours: (@payment.stipend.report == "hours" ? hours.to_d : nil),
                       reported_at: Time.current, returned_at: nil)
      StipendNotices.report_sent(@payment) if first_time && @payment.stipend.approval_applies?
      redirect_to my_payments_path,
                  notice: @payment.stipend.approval_applies? ? "Sent. You're paid once it's approved." : "Sent. Thank you."
    end

    private

    def require_user
      return if Current.user

      redirect_to signin_path, alert: "Please sign in to send your report."
    end

    def set_payment
      @payment = StipendPayment.pay.where(person_id: Current.user.people.active.select(:id))
                               .includes(stipend: :organization).find(params[:id])
      return if @payment.stipend.reports? && @payment.organization.stipends_enabled?

      redirect_to my_payments_path
    end
  end
end
