# frozen_string_literal: true

module Superadmin
  # Answering a lead from its page: a starting text, changed, and sent from
  # the rep's own inbox in the same thread.
  class SalesRepliesController < SalesController
    before_action :set_lead

    def new
      @text = ::Sales::Texts.replies.find_by(id: params[:text])
      @body = if @text then composer.reply(@text)
      else draft&.body || "\n\n#{from_rep.first_name}"
      end
      @subject = draft&.subject
    end

    def create
      @text = nil
      @body = params[:body].to_s
      @subject = params[:subject].to_s.squish.presence
      if params[:do] == "save"
        (draft || @lead.sales_emails.new(kind: "answer", status: "draft")).update!(sales_rep: from_rep, body: @body, subject: @subject, to_email: params[:to])
        return redirect_to(superadmin_sales_lead_path(@lead), notice: "Saved for later.", status: :see_other)
      end

      ::Sales::Sender.new(from_rep).answer!(@lead, body: @body, to: params[:to].to_s.strip.downcase, subject: @subject, by: Current.user)
      redirect_to superadmin_sales_lead_path(@lead), notice: "Sent. Choose what happens next.", status: :see_other
    rescue ::Sales::Sender::NotReady => e
      flash.now[:alert] = e.message
      render :new, status: :unprocessable_content
    end

    # Answered some other way, on the phone or in Gmail.
    def answered
      @lead.sales_emails.to_answer.update_all(answered_at: Time.current)
      redirect_to superadmin_sales_lead_path(@lead), notice: "Marked as answered.", status: :see_other
    end

    private

    def set_lead
      @lead = Lead.find(params[:id])
      return redirect_to(superadmin_sales_settings_path, alert: "Add a sales rep first.") unless from_rep
      return if action_name == "answered"

      @received = @lead.sales_emails.to_answer.order(:sent_at).last || @lead.sales_emails.where(kind: "received").order(:sent_at).last
      @to = params[:to].presence || @received&.from_email || @lead.email
      @contact = @lead.lead_contacts.find_by(email: @to) || @lead.main_contact
      @in_thread = @lead.sales_emails.where(status: %w[sent came_in]).where.not(gmail_thread_id: nil).exists?
      @texts = ::Sales::Texts.replies.to_a
    end

    # The inbox it goes out from: the person signed in, else the lead's rep.
    def from_rep
      @from_rep ||= [ SalesRep.for(Current.user), @lead.sales_rep, sales_rep ].compact.then { |reps| reps.find(&:inbox_connected?) || reps.first }
    end
    helper_method :from_rep

    def composer = ::Sales::Composer.new(@lead, from_rep, contact: @contact)
    def draft = @draft ||= @lead.sales_emails.find_by(kind: "answer", status: "draft")
  end
end
