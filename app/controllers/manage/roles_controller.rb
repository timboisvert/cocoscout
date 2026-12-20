# frozen_string_literal: true

module Manage
  class RolesController < Manage::ManageController
    include TalentPoolAccess
    include RoleFillAnswer

    before_action :set_production
    before_action :check_production_access
    before_action :set_role, only: %i[edit update destroy]
    before_action :ensure_user_is_manager
    # A change to the production's order reaches the coming dates that
    # still had it and have nobody cast (Show.following_order_of).
    around_action :carry_to_uncast_dates, only: %i[create update destroy reorder add_show add_segment update_segment remove_segment]
    helper_method :order_acts?, :order_path, :order_url_for

    # The production's running order, or its roles: every name edited where
    # it stands (role_editor_controller).
    def index
      load_order
    end

    # The window that adds one: an act or a show role, then everything about it.
    def new
      @role = new_role
      render layout: false
    end

    # The window for one role or act: its name, and who can fill it.
    def edit
      render layout: false
    end

    # like: the role to add another of, right after it.
    def create
      source = find_role(params[:like]) if params[:like].present?
      @role = source ? new_role(name: source.name, quantity: source.quantity, category: source.category, standing: source.standing) : new_role(role_params)
      source ? @role.fill_like(source) : answer_fill(@role)
      take_times(@role)
      return refuse unless @role.save

      put_in_order(after: source)
      added_like(source) if source
      show_order
    end

    def update
      @role.assign_attributes(role_params)
      answer_fill(@role)
      take_times(@role)
      return refuse unless @role.save

      show_order
    end

    def destroy
      name = @role.intermission? ? "The #{@role.name.downcase}" : @role.name
      @role.destroy!
      redirect_to order_path, notice: "#{name} was deleted.", status: :see_other
    end

    def reorder
      take_segments
      ids = Array(params[:role_ids]).map(&:to_i)
      ids.filter_map { |id| find_role(id) }.each_with_index { |role, index| role.update_columns(position: index) unless role.position == index }
      show_order
    end

    # A spot kept for a show (Tim, 2026-12-18: "when I click add, I should be
    # able to add a show as well"). A production has no date to choose one
    # for, so each date copies the spot and chooses its own show there.
    def add_show
      @role = new_role(name: Role::SHOW_SPOT_NAMES.values.first, category: Role::BREAK_CATEGORY, quantity: 1, show_spot: Role::SHOW_SPOT_NAMES.keys.first)
      return refuse unless @role.save

      @role.update_columns(order_segment_id: segment_owner.order_segments.find_by(id: params[:segment_id])&.id) if params[:segment_id].present?
      put_in_order
      return show_order if request.xhr?

      redirect_to order_path, notice: "There is a spot for a show. Each date chooses which show goes there.", status: :see_other
    end

    # A second stretch of the order (OrderSegment). The first time, what is
    # there becomes the first segment. A production's segments have names
    # only; a date's have hours too (Manage::DateOrdersController).
    def add_segment
      given = params.fetch(:segment, {})
      owner = segment_owner
      fields = segment_fields(given)
      owner.transaction do
        if owner.order_segments.none?
          first = owner.order_segments.create!({ position: 0 }.merge(segment_fields(given, first: true, upto: fields[:starts_minute])))
          ordered_roles.lineup.update_all(order_segment_id: first.id)
        end
        owner.order_segments.create!({ position: owner.order_segments.maximum(:position).to_i + 1, name: given[:name].to_s.strip.presence }.merge(fields))
      end
      redirect_to order_path, notice: "The segment was added. Move acts into it from their menus, or add new ones.", status: :see_other
    end

    def update_segment
      segment = segment_owner.order_segments.find(params.expect(:segment_id))
      given = params.fetch(:segment, {})
      return move_segment(segment, given[:move].to_s) if %w[up down].include?(given[:move].to_s)

      segment.name = given[:name].to_s.strip.presence if given.key?(:name)
      segment.assign_attributes(segment_fields(given))
      segment.ends_minute = nil unless segment.starts_minute
      segment.save!
      return show_order if request.xhr?

      notice = if given.key?(:own_times) && @show
        segment.own_times? ? "Each act in #{segment.label} has a time now. Enter them in the Starts column." : "Everyone in #{segment.label} is needed for the segment’s hours."
      else
        "#{segment.label} was changed."
      end
      redirect_to order_path, status: :see_other, notice: notice
    end

    # Its acts join the segment before it (the one after, for the first).
    # The last one left is no segment at all: the order is one list again.
    def remove_segment
      segments = segment_owner.order_segments.to_a
      segment = segments.find { |one| one.id == params.expect(:segment_id).to_i } or raise ActiveRecord::RecordNotFound
      at = segments.index(segment)
      name = segment.label(at + 1)
      others = segments - [ segment ]
      into = at.zero? ? others.first : segments[at - 1]
      segment_owner.transaction do
        segment.roles.update_all(order_segment_id: into.id)
        segment.destroy!
        if others.one?
          one_stretch_again(into)
          into.destroy!
        end
      end
      return show_order if request.xhr?

      redirect_to order_path, status: :see_other,
                  notice: (others.one? ? "#{name} was removed. The running order is one list again." : "#{name} was removed. Its acts are in #{into.label(others.index(into) + 1)}.")
    end

    private

    # A segment moved before the one above it, or after the one below, with
    # everything in it (keep_order puts its acts in their new place).
    def move_segment(segment, way)
      list = segment_owner.order_segments.to_a
      at = list.index(segment)
      to = way == "up" ? at - 1 : at + 1
      if to >= 0 && to < list.size
        list[at], list[to] = list[to], list[at]
        list.each_with_index { |one, i| one.update_columns(position: i) unless one.position == i }
      end
      return show_order if request.xhr?

      redirect_to order_path, status: :see_other, notice: "#{segment.label} was moved."
    end

    # The order page sends, with a new order, the segment each row now stands
    # under: a row dragged or moved across a heading changes segment.
    def take_segments
      given = params[:segments]
      return if given.blank?

      known = segment_owner.order_segments.pluck(:id)
      given.to_unsafe_h.each do |role_id, segment_id|
        next unless known.include?(segment_id.to_i) && (role = find_role(role_id.to_i))

        role.update_columns(order_segment_id: segment_id.to_i) unless role.order_segment_id == segment_id.to_i
      end
    end

    def carry_to_uncast_dates
      return yield if @show

      following = Show.following_order_of(@production)
      yield
      following.each { |show| RunningOrderReset.new(show.reload).perform! } if response.successful? || response.redirect?
    end

    # Whose segments these are, and what one holds: a production's has a name only.
    def segment_owner = @production
    def segment_fields(_given, first: false, upto: nil) = {}
    def one_stretch_again(_last) = nil

    # Show roles first, then the acts segment by segment.
    def keep_order = OrderSegment.arrange!(ordered_roles.reload, @production.order_segments.reload.to_a)

    # When the spot goes on, as the window's two time fields give it
    # (SpotTimes). What isn't sent stays as it is.
    def take_times(role)
      sent = params.fetch(:role, {})
      was = role.starts_minute
      role.starts_minute = SpotTimes.minute(sent[:starts_at]) if sent.key?(:starts_at)
      # A new start alone keeps how long the spot runs
      role.ends_minute = (role.ends_minute + role.starts_minute - was) % 1440 if !sent.key?(:ends_at) && was && role.starts_minute && role.ends_minute
      role.ends_minute = SpotTimes.minute(sent[:ends_at]) if sent.key?(:ends_at)
      role.ends_minute = nil unless role.starts_minute
      # The segment it is put in or moved to
      # A show role with no segment covers the whole show.
      return unless sent.key?(:order_segment_id)

      wanted = sent[:order_segment_id]
      return role.order_segment = nil if wanted.blank? && role.standing?
      return unless wanted.present? && (segment = segment_owner.order_segments.find_by(id: wanted))

      # Moved to a later segment it goes first there, and to an earlier one
      # last, so it keeps its place in the numbering ("It should honor its
      # number"). From no segment, it goes last.
      if role.persisted? && role.order_segment_id != segment.id
        places = segment_owner.order_segments.pluck(:id)
        later = places.index(role.order_segment_id) && places.index(segment.id) > places.index(role.order_segment_id)
        first = ordered_roles.where(order_segment_id: segment.id).minimum(:position)
        if later && first
          ordered_roles.where(order_segment_id: segment.id).update_all("position = position + 1")
          role.position = first
        else
          role.position = ordered_roles.maximum(:position).to_i + 1
        end
      end
      role.order_segment = segment
    end

    # What this edits: the production's own order, unless a date's
    # (Manage::DateOrdersController) says otherwise.
    def ordered_roles = @production.roles
    def new_role(given = {}) = @production.roles.new(given)
    def find_role(id) = @production.roles.find(id)
    def order_acts? = @production.act_based?
    def order_path = manage_casting_order_path(@production)
    def added_like(source) = (@role.update_columns(order_segment_id: source.order_segment_id) if source.order_segment_id)

    # Where each change goes: :new, :create, :reorder, :edit, :update, :destroy
    def order_url_for(what, role = nil)
      case what
      when :new then manage_new_casting_role_path(@production)
      when :create then manage_create_casting_role_path(@production)
      when :reorder then manage_reorder_casting_roles_path(@production)
      when :edit then manage_edit_casting_role_path(@production, role)
      when :update then manage_update_casting_role_path(@production, role)
      when :destroy then manage_destroy_casting_role_path(@production, role)
      when :segments then manage_casting_order_segments_path(@production)
      when :segment then manage_casting_order_segment_path(@production, role)
      end
    end

    # The page's own script asks for the order redrawn; a plain form is sent
    # back to the page.
    def show_order
      return redirect_to(order_path, status: :see_other) unless request.xhr?

      load_order
      render partial: "manage/roles/order", locals: { production: @production }
    end

    def refuse
      words = @role.errors.map { |error| error.attribute == :name && error.type == :taken ? "There is already a role called #{@role.name}." : error.full_message }.uniq.join(" ")
      return render(json: { error: words }, status: :unprocessable_content) if request.xhr?

      redirect_to order_path, alert: words, status: :see_other
    end

    # At the end, or right after the one it's like. The whole list is
    # numbered, since an older role may have no position of its own.
    def put_in_order(after: nil)
      order = ordered_roles.reload.to_a - [ @role ]
      order.insert(after ? order.index(after) + 1 : -1, @role).each_with_index { |role, index| role.update_columns(position: index) }
    end

    def load_order
      keep_order
      @change = helpers.current_user_can_manage?(@production)
      @roles = ordered_roles.reload.includes(:role_eligibilities, role_casting_labels: :casting_label).to_a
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
      @role = find_role(params.expect(:id))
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
      Role.editor_params(given, act_based: order_acts?)
    end
  end
end
