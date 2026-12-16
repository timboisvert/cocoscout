# frozen_string_literal: true

module Superadmin
  # Sales, Leads: the list, and one lead: who to talk to, what has
  # happened, and the one next thing to do.
  class SalesLeadsController < SalesController
    PER_PAGE = 50

    before_action :set_lead, except: %i[index new create bulk]

    def index
      @filters = params.permit(:stage, :program, :state, :rep, :email, :q, :calls).to_h.compact_blank
      leads = filtered(Lead.all).includes(:main_contact, :sales_rep, :sales_program)
      leads = @filters["calls"] ? leads.where(id: calls.map(&:id)).order(Arel.sql("next_step_at ASC NULLS LAST"), :chosen_at) : leads.order(Arel.sql("LOWER(leads.name)"), :id)
      @total = leads.count
      @pagy, @leads = pagy(leads, limit: PER_PAGE)
      @next_emails = SalesEmail.program.where(lead_id: @leads.map(&:id), status: %w[waiting approved]).order(:step).group_by(&:lead_id).transform_values(&:first)
      @states = Lead.where.not(state: nil).distinct.pluck(:state).sort
      @programs = SalesProgram.in_order.to_a
      @reps = SalesRep.current.to_a
    end

    def new = @lead = Lead.new(sales_rep: sales_rep)

    def create
      @lead = Lead.new(lead_params)
      @contact = LeadContact.new(contact_params)
      twin = LeadContact.find_by(email: @contact.email)&.lead if @contact.email
      @lead.errors.add(:base, "#{twin.name} already has that email address.") if twin
      if twin.nil? && @contact.tap(&:valid?).errors[:email].empty? && @lead.save
        @lead.lead_contacts.create!(contact_params) if contact_params.values.any?(&:present?)
        @lead.note!("added", "Added by hand.", by: Current.user)
        redirect_to superadmin_sales_lead_path(@lead), notice: "#{@lead.name} was added.", status: :see_other
      else
        flash.now[:alert] = @lead.errors.map(&:message).first || @contact.errors.map(&:message).first
        render :new, status: :unprocessable_content
      end
    end

    def show
      @emails = @lead.sales_emails.where.not(sent_at: nil).where(status: %w[sent came_in failed]).includes(:sales_rep).to_a
      @events = @lead.lead_events.includes(user: :default_person).to_a
      @coming = @lead.sales_emails.program.where(status: SalesEmail::WAITING).order(:step).first
      @to_answer = @lead.sales_emails.to_answer.order(:sent_at).last
      @contacts = @lead.lead_contacts.order(main: :desc, id: :asc).to_a
      @matches = @lead.lead_matches.waiting.includes(:organization).to_a
      @programs = SalesProgram.in_order.to_a
      @reps = SalesRep.current.to_a
      @titles = ::Sales::Texts.all.pluck(:key, :name).to_h
      @organizations = Organization.where.not(id: Lead.where.not(organization_id: nil).select(:organization_id)).order(created_at: :desc).pluck(:name, :id) unless @lead.organization
    end

    def edit; end

    def update
      if @lead.update(lead_params)
        redirect_to superadmin_sales_lead_path(@lead), notice: "Saved.", status: :see_other
      else
        flash.now[:alert] = @lead.errors.map(&:message).first
        render :edit, status: :unprocessable_content
      end
    end

    def destroy
      @lead.destroy!
      redirect_to superadmin_sales_leads_path, notice: "#{@lead.name} was deleted.", status: :see_other
    end

    # Choose the ticked ones to work, or give them to a rep.
    def bulk
      leads = Lead.where(id: Array(params[:ids]).first(1_000))
      return back_to_list(alert: "Tick the leads first.") if leads.none?

      rep = SalesRep.current.find_by(id: params[:rep]) || sales_rep
      return back_to_list(alert: "Add a sales rep first.") if rep.nil?

      if params[:do] == "choose"
        chosen = leads.where(stage: %w[new not_now]).to_a
        chosen.each do |lead|
          lead.update!(sales_rep: lead.sales_rep || rep)
          lead.move_to!("chosen", by: Current.user, because: "Chosen to work.")
        end
        back_to_list "#{helpers.pluralize(chosen.size, 'lead')} chosen. Their first emails are yours to approve as their days come."
      else
        count = leads.update_all(sales_rep_id: rep.id, updated_at: Time.current)
        back_to_list "#{helpers.pluralize(count, 'lead')} given to #{rep.name}."
      end
    end

    def stage
      stage = params[:stage].presence_in(Lead::BY_HAND)
      return redirect_to(superadmin_sales_lead_path(@lead), alert: "Choose a stage.", status: :see_other) if stage.nil?

      @lead.update!(sales_rep: @lead.sales_rep || sales_rep) if stage == "chosen"
      @lead.move_to!(stage, by: Current.user)
      month = day_from("#{params[:write_again]}-01")
      if stage == "not_now" && month
        @lead.update!(write_again_on: month, next_step: "Write again", next_step_at: ::Sales::Day.next_working(month).in_time_zone.change(hour: 9))
      end
      redirect_to superadmin_sales_lead_path(@lead), notice: "#{@lead.name} is now #{@lead.stage_name}.", status: :see_other
    end

    # Set it, or mark it as done: that goes in the history.
    def next_step
      if params[:done]
        @lead.note!(params[:demo] == "1" ? "demo" : "call", "Done: #{@lead.next_step || 'Called them'}#{". #{params[:note].squish}" if params[:note].present?}", by: Current.user)
        @lead.update!(next_step: nil, next_step_at: nil, **(params[:demo] == "1" ? { demo_at: Time.current } : {}))
        return redirect_to(superadmin_sales_lead_path(@lead), notice: "Done. Choose what happens next.", status: :see_other)
      end

      at = Time.zone.parse("#{params[:on]} #{params[:at].presence || '9:00'}") if day_from(params[:on])
      return redirect_to(superadmin_sales_lead_path(@lead), alert: "Enter what happens next, and the day.", status: :see_other) if params[:next_step].blank? || at.nil?

      @lead.update!(next_step: params[:next_step], next_step_at: at)
      redirect_to superadmin_sales_lead_path(@lead), notice: "Saved. It's on your list that day.", status: :see_other
    end

    def note
      return redirect_to(superadmin_sales_lead_path(@lead), alert: "Enter a note.", status: :see_other) if params[:body].blank?

      @lead.note!(params[:kind].presence_in(%w[note call demo]) || "note", params[:body].strip.first(5_000), by: Current.user)
      @lead.update!(demo_at: Time.current) if params[:kind] == "demo" && @lead.demo_at.nil?
      redirect_to superadmin_sales_lead_path(@lead), notice: "Added.", status: :see_other
    end

    def save_contact
      contact = params[:contact_id].present? ? @lead.lead_contacts.find(params[:contact_id]) : @lead.lead_contacts.new
      if contact.update(contact_params)
        contact.main! if params[:main] == "1"
        redirect_to superadmin_sales_lead_path(@lead), notice: "Saved.", status: :see_other
      else
        redirect_to superadmin_sales_lead_path(@lead), alert: contact.errors.map(&:message).first, status: :see_other
      end
    end

    def remove_contact
      contact = @lead.lead_contacts.find(params[:contact_id])
      contact.destroy!
      @lead.lead_contacts.order(:id).first&.main! if contact.main?
      redirect_to superadmin_sales_lead_path(@lead), notice: "Removed.", status: :see_other
    end

    private

    def set_lead = @lead = Lead.find(params[:id])

    def filtered(leads)
      leads = leads.where(stage: @filters["stage"]) if Lead::STAGES.key?(@filters["stage"])
      leads = leads.where(sales_program_id: @filters["program"] == "none" ? nil : @filters["program"]) if @filters["program"]
      leads = leads.where(state: @filters["state"]) if @filters["state"]
      leads = leads.where(sales_rep_id: @filters["rep"] == "none" ? nil : @filters["rep"]) if @filters["rep"]
      leads = { "yes" => leads.with_email, "no" => leads.without_email }.fetch(@filters["email"], leads)
      @filters["q"] ? leads.found(@filters["q"]) : leads
    end

    def lead_params
      given = params.expect(lead: %i[name kind city state website ticketing_site notes nonprofit sales_program_id sales_rep_id email_found_at])
      given[:time_zone] = StateTimeZone.for(UsStates.code(given[:state])) if given[:state].present?
      given
    end

    def contact_params = params.fetch(:contact, {}).permit(:name, :title, :email, :phone)

    def back_to_list(notice = nil, alert: nil)
      redirect_back_or_to superadmin_sales_leads_path, notice: notice, alert: alert, status: :see_other
    end
  end
end
