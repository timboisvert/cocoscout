# frozen_string_literal: true

module Manage
  # A person's dot menu on a sign-up's page (1.5.3): What they do, the talent
  # pools they're in, and casting them in a show. Each is a window loaded
  # when it opens; saving comes back to the same date's spots.
  class SignUpPeopleController < Manage::ManageController
    include TalentPoolAccess

    before_action :set_registration
    before_action :ensure_user_is_manager

    def does
      return head(:forbidden) unless can_set_labels?

      labels = CastingLabels.new(Current.organization)
      @chosen = labels.names_by_person([ @person.id ], CastingLabel::DOES)[@person.id] || []
      @names = (CastingLabel.choices(Current.organization, CastingLabel::DOES) | @chosen).sort_by(&:downcase)
      render layout: false
    end

    def update_does
      return head(:forbidden) unless can_set_labels?

      names = Array(params[:does]).map { |name| name.to_s.squish }.reject(&:blank?)
      if can_change_shared_pools?
        CastingLabel.start_list!(Current.organization, CastingLabel::DOES)
        Array(params[:new_does]).map { |name| name.to_s.squish }.reject(&:blank?).first(10).each do |name|
          next if Current.organization.casting_labels.where(kind: CastingLabel::DOES).exists?([ "lower(name) = ?", name.downcase ])

          Current.organization.casting_labels.create!(kind: CastingLabel::DOES, name: name)
          names << name
        end
      end
      CastingLabels.new(Current.organization).set!(@person, does: names)
      back "What #{@person.name} does was saved."
    rescue ActiveRecord::RecordInvalid => e
      back nil, e.record.errors.full_messages.to_sentence
    end

    def pools
      @pools = visible_pools.includes(:production).sort_by { |pool| pool.display_name.downcase }
      @member_ids = TalentPoolMembership.where(member: @person, talent_pool_id: @pools.map(&:id)).pluck(:talent_pool_id).to_set
      render layout: false
    end

    def update_pools
      wanted = Array(params[:pool_ids]).map(&:to_i).to_set
      pools = visible_pools.to_a.select { |pool| can_change_pool?(pool) }
      member_ids = TalentPoolMembership.where(member: @person, talent_pool_id: pools.map(&:id)).pluck(:talent_pool_id).to_set
      TalentPool.transaction do
        pools.each do |pool|
          if wanted.include?(pool.id) && !member_ids.include?(pool.id)
            @person.organizations << Current.organization unless @person.organizations.exists?(Current.organization.id)
            pool.add!(@person)
          elsif !wanted.include?(pool.id) && member_ids.include?(pool.id)
            pool.remove!(@person)
          end
        end
      end
      back "#{@person.name}'s talent pools were saved."
    end

    def cast
      @dates = castable_dates
      render layout: false
    end

    # Cast in a part on a date. Nobody is notified until the cast is, from
    # the date's cast page.
    def create_cast
      show_id, role_id = params[:part].to_s.split(":")
      show = castable_dates.find { |one| one.id == show_id.to_i }
      role = show&.available_roles&.find_by(id: role_id)
      return back(nil, "Choose a date and a part.") unless role

      when_words = show.date_and_time.strftime("%A, %B %-d")
      return back("#{@person.name} is already cast as #{role.name} on #{when_words}.") if show.show_person_role_assignments.exists?(assignable: @person, role: role)
      return back(nil, "#{role.name} on #{when_words} is already fully cast.") if role.fully_filled?(show)
      return back(nil, "#{@person.name} is not on the list of who can fill #{role.name}.") unless role.eligible?(@person)

      @person.organizations << Current.organization unless @person.organizations.exists?(Current.organization.id)
      show.show_person_role_assignments.create!(assignable: @person, role: role)
      back "#{@person.name} is cast as #{role.name} on #{when_words}. Nobody is notified until you notify the cast from that date's cast page."
    end

    private

    def set_registration
      return redirect_to(select_organization_path, alert: "Please select an organization first.") unless Current.organization

      @production = Current.organization.productions.find(params[:production_id])
      @sign_up_form = @production.sign_up_forms.find(params[:id])
      @registration = SignUpRegistration.joins(:sign_up_slot).where(sign_up_slots: { sign_up_form_id: @sign_up_form.id }).find(params[:registration_id])
      @person = @registration.person
      raise ActiveRecord::RecordNotFound unless @person
    end

    # The production's dates coming up that are cast, with their parts.
    def castable_dates
      @castable_dates ||= @production.shows.where(canceled: false, casting_enabled: true)
                                     .where("date_and_time > ?", Time.current.beginning_of_day)
                                     .order(:date_and_time).limit(20).to_a
    end

    def back(notice, alert = nil)
      redirect_to manage_signups_form_path(@production, @sign_up_form, instance_id: @registration.sign_up_slot.sign_up_form_instance_id),
                  notice: notice, alert: alert
    end
  end
end
