# frozen_string_literal: true

module Manage
  # "Who you cast from", one production's page: its own pool, the pools it
  # uses, what the people in those have to be good for, and who is left out.
  # The rule these add up to is CastFrom.
  class CastFromController < Manage::ManageController
    include TalentPoolAccess

    before_action :set_production
    before_action :check_production_access
    before_action :ensure_user_is_manager, except: :show

    def show
      @own_pool = @production.talent_pool
      @own_count = @own_pool.talent_pool_memberships.count
      @used_ids = @production.talent_pool_shares.pluck(:talent_pool_id).to_set
      # What it may use, with whatever it uses now.
      open_ids = TalentPool.open_to(@production).ids | @used_ids.to_a
      @pools = Current.organization.talent_pools.across_productions.where(id: open_ids).sort_by { |pool| [ @used_ids.include?(pool.id) ? 0 : 1, pool.name.downcase ] }
      @counts = TalentPoolMembership.where(talent_pool_id: @pools.map(&:id), member_type: "Person").group(:talent_pool_id).count
      @good_for = @production.good_for_labels.by_name.pluck(:name)
      load_good_for_words
      @left_outs = @production.production_left_outs.includes(person: { profile_headshots: { image_attachment: :blob } }).sort_by { |row| row.person.name.downcase }
      load_next_show
    end

    # Ticking a pool starts casting from it; unticking stops.
    def use_pool
      pool = TalentPool.open_to(@production).find_by(id: params[:pool_id]) || @production.used_pools.find(params[:pool_id])
      if params[:use] == "1"
        @production.talent_pool_shares.create_or_find_by!(talent_pool: pool)
        notice = "#{@production.name} casts from #{pool.name}."
      else
        @production.talent_pool_shares.where(talent_pool: pool).destroy_all
        notice = "#{@production.name} no longer casts from #{pool.name}. Dates they are already cast in do not change."
      end
      redirect_to manage_casting_talent_pool_path(@production), notice: notice
    end

    def update_good_for
      @production.good_for_labels = CastingLabel.named(Current.organization, CastingLabel::GOOD_FOR, params[:good_for])
      redirect_to manage_casting_talent_pool_path(@production), notice: "Who you cast from was updated."
    end

    def put_back
      left_out = @production.production_left_outs.find_by!(person_id: params[:person_id])
      name = left_out.person.name
      left_out.destroy!
      redirect_to manage_casting_talent_pool_path(@production), notice: "#{name} can be cast in #{@production.name} again."
    end

    private

    def set_production
      return redirect_to(select_organization_path, alert: "Please select an organization first.") unless Current.organization

      @production = Current.organization.productions.find(params[:production_id])
      sync_current_production(@production)
    end

    def load_good_for_words
      in_pools = TalentPoolMembership.where(talent_pool_id: @used_ids.to_a, member_type: "Person").distinct.pluck(:member_id)
      @in_pools = in_pools.size
      return if @good_for.empty?

      fit = Person.where(id: in_pools)
      @production.good_for_labels.each { |label| fit = fit.where(id: PersonCastingLabel.where(casting_label_id: label.id).select(:person_id)) }
      @fit = fit.count
    end

    def load_next_show
      @next_show = @production.shows.where(canceled: false, casting_enabled: true, date_and_time: Time.current..).order(:date_and_time).first
      return unless @next_show

      @can_be_cast = @production.cast_from_ids.size
      @answered = @next_show.show_availabilities.where(available_entity_type: "Person").distinct.count(:available_entity_id)
    end
  end
end
