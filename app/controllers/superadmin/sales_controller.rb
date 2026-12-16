# frozen_string_literal: true

module Superadmin
  # Sales (Tim, 2026-12-16): leads, the emails to them, the offer, and what
  # each rep has earned. Superadmins only, and nothing here is ever shown to
  # an organization. Every page of it is a controller of this one's, named
  # flat (SalesLeadsController) so ::Sales, its services, keeps its name.
  class SalesController < FinancesController
    MOST_CALLS = 3

    helper SalesHelper
    helper_method :sales_rep
    rescue_from ::Sales::Sender::NotReady, with: :not_ready

    def index
      @replies = SalesEmail.to_answer.includes(:lead).order(:sent_at).to_a
      @matches = LeadMatch.waiting.includes(:lead, :organization).order(:id).to_a
      @calls = calls
      @day = ::Sales::Day.new(sales_rep) if sales_rep
      @failed = SalesEmail.where(status: "failed").where(updated_at: 14.days.ago..).includes(:lead).to_a
      @stages = Lead.group(:stage).count
      @leads_count = @stages.values.sum
      @sheets_count = LeadImport.where(status: "added").count
      @owed_cents = CommissionMonth.ready.sum(&:owed_cents)
    end

    private

    # Whoever is signed in, if they sell; else the first rep, so Tim sees
    # the same day Andie does.
    def sales_rep = @sales_rep ||= SalesRep.for(Current.user).then { |rep| rep if rep&.current? } || SalesRep.current.first

    # Due today or before, then leads with no email that someone chose to
    # work, up to three in a day.
    def calls
      due = Lead.where(next_step_at: ..Date.current.end_of_day).where.not(stage: %w[not_a_fit unsubscribed]).includes(:main_contact).order(:next_step_at).to_a
      more = MOST_CALLS - due.size
      return due if more <= 0

      due + Lead.where(stage: "chosen", next_step_at: nil).without_email.includes(:main_contact).order(:chosen_at, :id).limit(more)
    end

    def not_ready(error)
      redirect_back_or_to superadmin_sales_path, alert: error.message, status: :see_other
    end

    def day_from(text)
      Date.iso8601(text.to_s)
    rescue Date::Error
      nil
    end
  end
end
