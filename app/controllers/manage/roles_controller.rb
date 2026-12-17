# frozen_string_literal: true

module Manage
  class RolesController < Manage::ManageController
    include TalentPoolAccess
    include RoleFillAnswer

    before_action :set_production, except: [ :org_index ]
    before_action :check_production_access, except: [ :org_index ]
    before_action :set_role, only: %i[edit update destroy]
    before_action :ensure_user_is_manager, except: [ :org_index ]

    # Org-level roles index (moved from org_roles_controller)
    def org_index
      # Exclude third-party productions (no casting/roles), filtered by user access
      @productions = Current.user.accessible_productions.castable
                             .includes(:roles)
                             .order(:name)
      # With exactly one castable production the list is a one-row picker —
      # go straight to that production's roles.
      if @productions.one?
        redirect_to manage_casting_order_path(@productions.first) and return
      end
    end

    # The production's running order, or its roles: every name edited where
    # it stands (role_editor_controller).
    def index
      load_order
    end

    # The window that adds one: an act or a show role, then everything about it.
    def new
      @role = @production.roles.new
      render layout: false
    end

    # The window for one role or act: its name, and who can fill it.
    def edit
      render layout: false
    end

    # like: the role to add another of, right after it.
    def create
      source = @production.roles.find(params[:like]) if params[:like].present?
      @role = source ? @production.roles.new(name: source.name, quantity: source.quantity, category: source.category, standing: source.standing) : @production.roles.new(role_params)
      source ? @role.fill_like(source) : answer_fill(@role)
      return refuse unless @role.save

      put_in_order(after: source)
      show_order
    end

    def update
      @role.assign_attributes(role_params)
      answer_fill(@role)
      return refuse unless @role.save

      show_order
    end

    def destroy
      name = @role.break? ? "The #{@role.name.downcase}" : @role.name
      @role.destroy!
      redirect_to manage_casting_order_path(@production), notice: "#{name} was deleted.", status: :see_other
    end

    def reorder
      ids = Array(params[:role_ids]).map(&:to_i)
      roles = @production.roles.where(id: ids).index_by(&:id)
      ids.filter_map { |id| roles[id] }.each_with_index { |role, index| role.update_columns(position: index) unless role.position == index }
      show_order
    end

    private

    # The page's own script asks for the order redrawn; a plain form is sent
    # back to the page.
    def show_order
      return redirect_to(manage_casting_order_path(@production), status: :see_other) unless request.xhr?

      load_order
      render partial: "manage/roles/order", locals: { production: @production }
    end

    def refuse
      words = @role.errors.map { |error| error.attribute == :name && error.type == :taken ? "There is already a role called #{@role.name}." : error.full_message }.uniq.join(" ")
      return render(json: { error: words }, status: :unprocessable_content) if request.xhr?

      redirect_to manage_casting_order_path(@production), alert: words, status: :see_other
    end

    # At the end, or right after the one it's like. The whole list is
    # numbered, since an older role may have no position of its own.
    def put_in_order(after: nil)
      order = @production.roles.reload.to_a - [ @role ]
      order.insert(after ? order.index(after) + 1 : -1, @role).each_with_index { |role, index| role.update_columns(position: index) }
    end

    def load_order
      @change = helpers.current_user_can_manage?(@production)
      @roles = @production.roles.reload.includes(:role_eligibilities, role_casting_labels: :casting_label).to_a
      chosen = Person.where(id: @roles.select(&:restricted?).flat_map(&:fill_person_ids)).pluck(:id, :name).to_h
      @chosen_names = @roles.select(&:restricted?).to_h { |role| [ role.id, chosen.values_at(*role.fill_person_ids).compact.sort_by(&:downcase) ] }
      # Who comes out of a date still to come if a role is deleted. Acts are
      # copied onto each date, so deleting one here changes none.
      @cast_counts = ShowPersonRoleAssignment.joins(:show).where(role_id: @roles.map(&:id), shows: { date_and_time: Time.current.. })
                                             .group(:role_id).distinct.count(Arel.sql("COALESCE(assignable_id::text, guest_name)"))
      @saved_lineups = Current.organization.saved_lineups.where(act_based: @production.act_based?).by_name.to_a
    end

    def set_production
      unless Current.organization
        redirect_to select_organization_path, alert: "Please select an organization first."
        return
      end
      @production = Current.organization.productions.find(params.expect(:production_id))
      sync_current_production(@production)
    end

    def set_role
      @role = @production.roles.find(params.expect(:id))
    end

    # `category` says which kind it is in a running order; Role.editor_params
    # turns it into the right shape (acts, intermissions, and show roles only
    # exist there). What isn't sent stays as it is.
    def role_params
      given = params.fetch(:role, {}).permit(:name, :quantity, :category).to_h
      if @role&.persisted?
        given["category"] ||= { "act" => "performing" }.fetch(@role.lineup_kind, @role.lineup_kind)
        given["quantity"] ||= @role.quantity
      end
      Role.editor_params(given, act_based: @production.act_based?)
    end
  end
end
