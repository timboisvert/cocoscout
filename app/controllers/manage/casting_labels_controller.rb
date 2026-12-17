# frozen_string_literal: true

module Manage
  # "What they do" and "Good for": one person's, several people's at once, and
  # the organization's two lists themselves.
  class CastingLabelsController < Manage::ManageController
    include TalentPoolAccess

    before_action :ensure_can_set_labels
    before_action :ensure_can_change_lists, only: :update
    before_action :set_person, only: %i[person update_person]

    # The two lists to tick, for one person or (no person) for several.
    def person
      load_choices
      @suggested = @labels.suggested_does(@person)
      render layout: false
    end

    def update_person
      CastingLabels.new(Current.organization).set!(@person, does: Array(params[:does]), good_for: Array(params[:good_for]))
      redirect_back_or_to(manage_person_path(@person), notice: "#{@person.name} was updated.")
    end

    def add_to_people
      people = casting_people.where(id: Array(params[:person_ids])).to_a
      CastingLabels.new(Current.organization).add!(people, does: Array(params[:does]), good_for: Array(params[:good_for])) if people.any?
      redirect_back_or_to(manage_casting_talent_pools_path, notice: "#{people.size} #{'person'.pluralize(people.size)} updated.")
    end

    # Change these lists
    def edit
      @lists = CastingLabel::KINDS.index_with do |kind|
        CastingLabel.start_list!(Current.organization, kind) if can_change_shared_pools?
        Current.organization.casting_labels.where(kind: kind).by_name.to_a
      end
      @counts = PersonCastingLabel.where(casting_label_id: @lists.values.flatten.map(&:id)).group(:casting_label_id).count
      render layout: false
    end

    def update
      CastingLabels.new(Current.organization).rewrite_lists!(params.permit(names: {}, new_names: {}, remove: []))
      redirect_back_or_to(manage_casting_talent_pools_path, notice: "The lists were updated.")
    rescue ActiveRecord::RecordInvalid => e
      redirect_back_or_to(manage_casting_talent_pools_path, alert: "#{e.record.name.presence || 'A blank name'} #{e.record.errors[:name].first}.")
    end

    private

    def ensure_can_set_labels
      return redirect_to(select_organization_path, alert: "Please select an organization first.") unless Current.organization

      no_pool_access unless can_set_labels?
    end

    def ensure_can_change_lists
      no_pool_access unless can_change_shared_pools?
    end

    # In Contacts, or in one of the organization's pools without being there.
    def casting_people
      in_pools = TalentPoolMembership.where(member_type: "Person", talent_pool_id: Current.organization.talent_pools.select(:id)).select(:member_id)
      Person.where(id: Current.organization.people.select(:id)).or(Person.where(id: in_pools))
    end

    def set_person = @person = casting_people.find(params[:person_id])

    def load_choices
      @labels = CastingLabels.new(Current.organization)
      @does = @labels.names_by_person([ @person.id ], CastingLabel::DOES)[@person.id] || []
      @good_for = @labels.names_by_person([ @person.id ], CastingLabel::GOOD_FOR)[@person.id] || []
    end
  end
end
