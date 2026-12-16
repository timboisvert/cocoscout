# frozen_string_literal: true

module Superadmin
  # Sales, Emails: the programs, the first emails a rep reads and approves
  # each day, and the follow-ups that go by themselves.
  class SalesEmailsController < SalesController
    before_action :set_program, only: %i[program update_program test_program]
    before_action :need_a_rep, only: %i[today approve skip follow_ups]

    def index
      @programs = SalesProgram.in_order.to_a
      @lead_counts = Lead.group(:sales_program_id).count
      @written_to = SalesEmail.program.sent.joins(:lead).group("leads.sales_program_id").distinct.count(:lead_id)
      @day = ::Sales::Day.new(sales_rep) if sales_rep
      @held = SalesEmail.program.where(status: "held").count
    end

    def today
      @day = ::Sales::Day.new(sales_rep)
      @to_read = @day.to_read
      @lead = @to_read.find { |lead| lead.id == params[:lead].to_i } || @to_read.first
      @missing = ::Sales::Settings.missing(sales_rep)
      @written = ::Sales::Composer.new(@lead, sales_rep, sentence: MARK).program_email(1) if @lead
    end

    # Where the sentence goes in the preview, so it can be shown in pink and
    # changed as it's written.
    MARK = "SENTENCE-GOES-HERE"

    def approve
      lead = Lead.find(params[:lead_id])
      ::Sales::Sender.approve!(lead, sales_rep, sentence: params[:sentence], by: Current.user)
      redirect_to superadmin_sales_today_path, notice: "Approved. #{lead.name} is written to today.", status: :see_other
    rescue ::Sales::Sender::NotReady => e
      redirect_to superadmin_sales_today_path(lead: lead.id), alert: e.message, status: :see_other
    end

    def skip
      lead = Lead.find(params[:lead_id])
      ::Sales::Sender.skip_today!(lead, sales_rep)
      redirect_to superadmin_sales_today_path, notice: "#{lead.name} is back on the next working day.", status: :see_other
    end

    def follow_ups
      coming = SalesEmail.program.where("step > 1").joins(:lead).includes(lead: :sales_program)
      @held = SalesEmail.program.where(status: %w[held failed]).includes(lead: :sales_program).order(:due_on, :id).to_a
      @coming = coming.where(status: "waiting", due_on: ..(Date.current + 14), leads: { stage: Lead::WRITTEN_TO }).order(:due_on, :id).group_by { |email| [ email.due_on, email.lead.emails_wait_until, Date.current ].compact.max }.sort.to_h
      @titles = ::Sales::Texts.all.pluck(:key, :name).to_h
    end

    # Hold one, or let it go.
    def hold
      email = SalesEmail.program.where(status: %w[waiting held failed]).find(params[:id])
      if params[:hold] == "1"
        email.update!(status: "held", held_because: "Held by #{Current.user.person&.first_name || 'a superadmin'}.")
        notice = "Email #{email.step} to #{email.lead.name} is held."
      else
        email.update!(status: email.first? ? "approved" : "waiting", held_because: nil, sent_at: nil)
        notice = "Email #{email.step} to #{email.lead.name} goes out on its day."
      end
      redirect_back_or_to superadmin_sales_follow_ups_path, notice: notice, status: :see_other
    end

    def program
      leads = Lead.where(sales_program: @program)
      sent = SalesEmail.program.sent.where(lead_id: leads.select(:id))
      @sent_by_step = sent.group(:step).count
      written = sent.distinct.pluck(:lead_id)
      @written_to = written.size
      @replied = SalesEmail.where(kind: "received", lead_id: written).distinct.count(:lead_id)
      @demos = leads.where(id: written).where.not(demo_at: nil).count
      @signed_up = leads.where(id: written).where.not(organization_id: nil).count
      @texts = (1..SalesProgram::STEPS).map { |step| ::Sales::Texts.for_step(@program, step) }
      @waiting = leads.where(stage: "chosen").count
    end

    def update_program
      case params[:do]
      when "pause" then @program.update!(paused_at: Time.current)
      when "resume" then @program.update!(paused_at: nil)
      else
        day = day_from(params[:starts_on])
        return redirect_to(superadmin_sales_program_path(@program), alert: "Choose a day.", status: :see_other) if day.nil?

        @program.update!(starts_on: day)
      end
      words = { "pause" => "#{@program.name} is paused. Nothing in it goes out.", "resume" => "#{@program.name} goes out again." }
      redirect_to superadmin_sales_program_path(@program), notice: words[params[:do]] || "First emails start on #{@program.starts_on.strftime('%B %-d, %Y')}.", status: :see_other
    end

    # All four, to the rep's own inbox.
    def test_program
      raise ::Sales::Sender::NotReady, "Add a sales rep first." unless sales_rep

      sample = ::Sales::Composer.sample(sales_rep, program: @program)
      (1..SalesProgram::STEPS).each do |step|
        written = sample.program_email(step)
        ::Sales::Sender.new(sales_rep).test!(subject: written.subject, body: written.body, footer: sample.footer)
      end
      redirect_to superadmin_sales_program_path(@program), notice: "All four are on their way to #{sales_rep.inbox_email}.", status: :see_other
    end

    private

    def set_program = @program = SalesProgram.find(params[:id])

    def need_a_rep
      redirect_to superadmin_sales_settings_path, alert: "Add a sales rep first." unless sales_rep
    end
  end
end
