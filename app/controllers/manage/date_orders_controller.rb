# frozen_string_literal: true

module Manage
  # One date's own running order, or its own roles, changed on its cast page
  # (Tim, 2026-12-20: "get rid of this /order page ... editing the running
  # order happens right here on the same page"). A date that still uses the
  # production's gets a copy of it at the first change, with its cast kept.
  class DateOrdersController < Manage::RolesController
    before_action :take_own_order, only: %i[create update destroy reorder add_show times add_segment update_segment remove_segment]
    # Linked dates that keep one cast take the change to the roles too.
    after_action :reach_linked_dates, only: %i[create update destroy reorder reset add_show times add_segment update_segment remove_segment]
    helper_method :guest_show_choices

    # The order is on the cast page now; an old link goes there.
    def index
      redirect_to order_path, status: :see_other
    end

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

    # A spot that holds another show: a contracted show inside this one.
    # Nobody is cast in it here; its people and its pay stay its own.
    def add_show
      guest = guest_show_choices.find { |show| show.id == params[:guest_show_id].to_i }
      kind = Role::SHOW_SPOT_NAMES.key?(params[:guest_show_id].to_s) ? params[:guest_show_id].to_s : nil
      return redirect_to(order_path, alert: "Choose a show, or a kind of show to choose later.", status: :see_other) unless guest || kind

      # The show for a spot that was kept for one
      if (slot = params[:slot].presence && ordered_roles.find_by(id: params[:slot])) && slot.show_to_choose?
        return redirect_to(order_path, alert: "Choose which show goes there.", status: :see_other) unless guest

        # The spot keeps its own name; the show's is read from the show (Role#spot_title).
        slot.update!(guest_show: guest, starts_minute: nil, ends_minute: nil)
        keep_time_order
        return redirect_to(order_path, notice: "#{guest.display_name} is in this #{helpers.front_kind(@show)} at #{guest.date_and_time.strftime('%-l:%M %p')}.", status: :see_other)
      end

      @role = new_role(name: Role::SHOW_SPOT_NAMES.fetch(kind || "later"),
                       category: Role::BREAK_CATEGORY, quantity: 1, guest_show: guest, show_spot: (kind unless guest))
      unless guest
        @role.starts_minute = SpotTimes.minute(params[:starts_at])
        @role.ends_minute = SpotTimes.minute(params[:ends_at])
      end
      return refuse unless @role.save

      # Where it was put: first, or after a chosen spot (last when neither).
      # An order by times sorts it in by its own time afterward.
      order = ordered_roles.reload.to_a - [ @role ]
      lineup = order.reject(&:standing?)
      at = case params[:after].to_s
      when "first" then lineup.first ? order.index(lineup.first) : -1
      when /\A\d+\z/ then (found = order.index { |role| role.id == params[:after].to_i }) ? found + 1 : -1
      else -1
      end
      order.insert(at, @role).each_with_index { |role, index| role.update_columns(position: index) }
      # In segments, it joins the segment of the spot it was put after
      if @show.segmented?
        beside = at == -1 ? nil : (params[:after].to_s == "first" ? lineup.first : order[at - 1])
        chosen = @show.order_segments.find_by(id: params[:segment_id]) if params[:segment_id].present?
        @role.update_columns(order_segment_id: (chosen&.id || beside&.order_segment_id || (params[:after].to_s == "first" ? @show.order_segments.first : @show.order_segments.last).id))
      end
      keep_time_order
      redirect_to order_path, status: :see_other,
                  notice: (guest ? "#{@role.name} is in this #{helpers.front_kind(@show)} at #{guest.date_and_time.strftime('%-l:%M %p')}." : "There is a spot for a show. Choose which show from its menu when you know.")
    end

    # By times, a spot that is moved takes the time of the place it lands
    # in, so two spots swapped swap their times. One that runs for a set
    # length keeps its length, and the spot after it starts when it ends.
    def reorder
      take_segments
      SpotTimes.retime!(@show, Array(params[:role_ids]).map(&:to_i)) if @show.any_times?
      super
    end

    # An order that is one stretch: each act has a time, or the acts are
    # only numbered. A date in segments answers segment by segment.
    def times
      @show.update_columns(order_by_times: params[:own_times] == "1", updated_at: Time.current)
      keep_order
      redirect_to order_path, status: :see_other,
                  notice: (params[:own_times] == "1" ? "Each act has a time now. Enter them in the Starts column." : "The acts are numbered, with no times of their own.")
    end

    def reset
      RunningOrderReset.new(@show).perform!
      redirect_to order_path, notice: "This date uses the production’s #{order_acts? ? 'running order' : 'roles'} again.", status: :see_other
    end

    private

    # Segment by segment, and by time where each act has one.
    def keep_order = SpotTimes.sort!(@show)
    alias_method :keep_time_order, :keep_order

    def segment_owner = @show

    # A date's segment has hours, and its own answer about times. The first
    # one starts when the date does and ends when the second starts.
    def segment_fields(given, first: false, upto: nil)
      if first
        opening = @show.date_and_time
        return { own_times: @show.order_by_times?, starts_minute: opening.hour * 60 + opening.min, ends_minute: upto }
      end
      fields = {}
      fields[:starts_minute] = SpotTimes.minute(given[:starts_at]) if given.key?(:starts_at)
      fields[:ends_minute] = SpotTimes.minute(given[:ends_at]) if given.key?(:ends_at)
      fields[:own_times] = given[:own_times] == "1" if given.key?(:own_times)
      fields
    end

    # The last segment left is no segment: its answer about times is the date's again.
    def one_stretch_again(last) = @show.update_columns(order_by_times: last.own_times?, updated_at: Time.current)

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
      own_segment_params
      @role = find_role(params[:id]) if params[:id]
    end

    # A page drawn while the date still used the production's order names
    # the production's segments; the date's copy of each is at the same place.
    def own_segment_params
      params[:segment_id] = own_segment_id(params[:segment_id]) if params[:segment_id].present?
      params[:role][:order_segment_id] = own_segment_id(params[:role][:order_segment_id]) if params[:role].is_a?(ActionController::Parameters) && params[:role][:order_segment_id].present?
      params[:segments]&.each_key { |key| params[:segments][key] = own_segment_id(params[:segments][key]) } if params[:segments].is_a?(ActionController::Parameters)
    end

    def own_segment_id(id)
      return id if @show.order_segments.any? { |one| one.id == id.to_i }

      from = @production.order_segments.find { |one| one.id == id.to_i } or return id
      @show.order_segments.find { |one| one.position == from.position }&.id || id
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

    # The shows that can go inside this one: the organization's other
    # shows on during its hours, not already in its order.
    def guest_show_choices = @guest_show_choices ||= @show.shows_on_during

    def order_acts? = @show.act_based?
    def order_path = manage_casting_show_cast_path(@production, @show)

    # The cast page draws its board again itself (casting#board), so a change
    # sent from it is answered with nothing to draw.
    def show_order
      return redirect_to(order_path, status: :see_other) unless request.xhr?

      keep_order
      head :no_content
    end

    def order_url_for(what, role = nil)
      case what
      when :new then manage_new_casting_show_role_path(@production, @show)
      when :create then manage_create_casting_show_role_path(@production, @show)
      when :reorder then manage_reorder_casting_show_roles_path(@production, @show)
      when :edit then manage_edit_casting_show_role_path(@production, @show, role)
      when :update then manage_update_casting_show_role_path(@production, @show, role)
      when :destroy then manage_destroy_casting_show_role_path(@production, @show, role)
      when :segments then manage_casting_show_order_segments_path(@production, @show)
      when :segment then manage_casting_show_order_segment_path(@production, @show, role)
      end
    end

    # The same act twice is usually the same person, so it can bring its cast.
    def added_like(source)
      @role.update_columns(order_segment_id: source.order_segment_id) if source.order_segment_id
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
