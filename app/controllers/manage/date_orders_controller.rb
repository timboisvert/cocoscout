# frozen_string_literal: true

module Manage
  # One date's own running order, or its own roles, in the same editor as the
  # production's (RolesController). A date that still uses the production's
  # gets a copy of it at the first change, with its cast kept.
  class DateOrdersController < Manage::RolesController
    before_action :take_own_order, only: %i[create update destroy reorder]
    # Linked dates that keep one cast take the change to the roles too.
    after_action :reach_linked_dates, only: %i[create update destroy reorder reset]

    # A role can't hold fewer people than are cast in it.
    def update
      wanted = params.dig(:role, :quantity)
      cast = @show.show_person_role_assignments.where(role: @role).count
      if wanted.present? && wanted.to_i < cast
        @role.errors.add(:base, "#{cast} people are cast as #{@role.name}. Remove someone from it first.")
        return refuse
      end
      super
    end

    def reset
      RunningOrderReset.new(@show).perform!
      redirect_to order_path, notice: "This date uses the production’s #{order_acts? ? 'running order' : 'roles'} again.", status: :see_other
    end

    private

    def reach_linked_dates
      LinkedCastSync.new(@show.reload).push! if response.successful? || response.redirect?
    end

    # Runs before every action here: production, access, then the date.
    def set_production
      super
      @show = @production.shows.find(params.expect(:show_id)) unless performed?
    end

    # What a page drawn before the copy was made calls each role, the copy
    # answers to.
    def take_own_order
      @copied = @show.ensure_custom_running_order!
      @show.reload
      @role = find_role(params[:id]) if params[:id]
    end

    def ordered_roles = @show.available_roles
    def new_role(given = {}) = @show.custom_roles.new({ production: @production }.merge(given))

    def find_role(id)
      ordered_roles.find_by(id: id) || @copied&.dig(id.to_i) || copy_of(@production.roles.find(id))
    end

    def copy_of(role)
      raise ActiveRecord::RecordNotFound unless @show.use_custom_roles?

      key = Role.match_key_for(role, role.siblings.to_a)
      Role.match_keys_for(@show.custom_roles.to_a).fetch(key) { raise ActiveRecord::RecordNotFound }
    end

    def order_acts? = @show.act_based?
    def order_path = manage_casting_show_order_path(@production, @show)

    def order_url_for(what, role = nil)
      case what
      when :new then manage_new_casting_show_role_path(@production, @show)
      when :create then manage_create_casting_show_role_path(@production, @show)
      when :reorder then manage_reorder_casting_show_roles_path(@production, @show)
      when :edit then manage_edit_casting_show_role_path(@production, @show, role)
      when :update then manage_update_casting_show_role_path(@production, @show, role)
      when :destroy then manage_destroy_casting_show_role_path(@production, @show, role)
      end
    end

    # The same act twice is usually the same person, so it can bring its cast.
    def added_like(source)
      return unless params[:with_cast]

      @show.show_person_role_assignments.where(role: source).order(:position).each do |cast|
        @show.show_person_role_assignments.create!(role: @role, assignable_type: cast.assignable_type, assignable_id: cast.assignable_id,
                                                   guest_name: cast.guest_name, guest_email: cast.guest_email)
      end
    end

    def load_order
      super
      @saved_lineups = []
      @cast_names = @show.show_person_role_assignments.includes(:assignable).group_by(&:role_id).transform_values { |cast| cast.map { |one| one.assignable&.name || one.guest_name } }
    end
  end
end
