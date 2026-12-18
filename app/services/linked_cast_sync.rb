# frozen_string_literal: true

# Linked dates keep one cast (Tim, 2026-12-18: "a setting that keeps linked
# shows synced. When you change one of them, you change all of them"). While
# a date keeps in step (Show#syncs_linked_casting?), a change to its roles
# or its cast is carried to the linked dates that keep in step too, at once.
# It replaced the "Copy this date to them" bar on the cast page.
#
# A date that is cast on its own is left alone, and so is everything linked
# to it from its side: nothing it does reaches the others.
class LinkedCastSync
  def initialize(show)
    @show = show
  end

  # The linked dates this one's changes reach.
  def peers
    return [] unless @show.linked? && @show.syncs_linked_casting?

    @peers ||= @show.linked_shows.reject(&:canceled).select(&:syncs_linked_casting?)
  end

  def syncing? = peers.any?

  # Make every date in step with this one: its roles or running order, and
  # who is cast in each. Someone already cast in the same spot is left as
  # they are, so whoever was notified stays notified.
  def push!
    return 0 if peers.empty?

    source_roles = @show.available_roles.to_a
    by_role = @show.show_person_role_assignments.to_a.group_by(&:role_id)
    source_keys = Role.match_keys_for(source_roles).invert
    ActiveRecord::Base.transaction do
      peers.each do |target|
        match_roles(target, source_roles)
        target_roles = Role.match_keys_for(target.available_roles.reload.to_a)
        wanted = {}
        source_roles.each do |role|
          into = target_roles[source_keys[role]] or next
          by_role[role.id].to_a.each { |cast| wanted[[ into.id, cast.assignable_type, cast.assignable_id, cast.guest_name ]] = cast }
        end
        have = target.show_person_role_assignments.to_a.index_by { |cast| [ cast.role_id, cast.assignable_type, cast.assignable_id, cast.guest_name ] }
        (have.keys - wanted.keys).each { |key| have[key].destroy! }
        wanted.each do |key, cast|
          if (there = have[key])
            there.update_columns(position: cast.position) unless there.position == cast.position
          else
            target.show_person_role_assignments.create!(role_id: key[0], assignable_type: cast.assignable_type, assignable_id: cast.assignable_id,
                                                        guest_name: cast.guest_name, guest_email: cast.guest_email, position: cast.position)
          end
        end
        # A cast that changed is no longer the one that was finalized.
        target.reopen_casting! if target.casting_finalized? && (have.keys.sort_by(&:to_s) != wanted.keys.sort_by(&:to_s))
      end
    end
    peers.size
  end

  # Whether another date has other roles or another cast than this one.
  def differs_from?(other)
    self.class.picture(@show) != self.class.picture(other)
  end

  # A date's roles and cast, in words two dates can be compared by.
  def self.picture(show)
    roles = show.available_roles.includes(:role_eligibilities, :role_casting_labels).to_a
    keys = Role.match_keys_for(roles).invert
    cast = show.show_person_role_assignments.to_a.group_by(&:role_id)
    roles.map do |role|
      [ keys[role].to_s, role.quantity, role.category, role.standing, role.fill_key,
        cast[role.id].to_a.map { |one| [ one.assignable_type, one.assignable_id, one.guest_name ].join(":") }.sort ]
    end
  end

  private

  # The target's roles become this date's: by name and place among the
  # same-named, as copying to linked dates always matched them.
  # A time on this date, as the same point in a linked date that starts
  # earlier or later (a 7:00 and a 9:30 of one night).
  def later(minute, target)
    return nil unless minute

    (minute + ((target.date_and_time - @show.date_and_time) / 60).round) % 1440
  end

  # The target's segments become this date's, place by place, with their
  # hours moved as the acts' times are: { this date's segment id => the target's }.
  def match_segments(target)
    target.update_columns(order_by_times: @show[:order_by_times]) unless target[:order_by_times] == @show[:order_by_times]
    mine = @show.order_segments.reload.to_a
    theirs = target.order_segments.reload.to_a
    theirs.drop(mine.size).each(&:destroy!)
    mine.each_with_index.to_h do |from, index|
      segment = theirs[index] || target.order_segments.new
      segment.update!(position: from.position, name: from.name, own_times: from.own_times,
                      starts_minute: later(from.starts_minute, target), ends_minute: later(from.ends_minute, target))
      [ from.id, segment ]
    end
  end

  def match_roles(target, source_roles)
    return if !@show.use_custom_roles? && !target.use_custom_roles?

    target.update!(use_custom_roles: true)
    segments = match_segments(target)
    existing = Role.match_keys_for(target.custom_roles.reload)
    source = Role.match_keys_for(source_roles)
    existing.each { |key, role| role.destroy! unless source.key?(key) }
    source.each do |key, from|
      role = existing[key] || target.custom_roles.new(name: from.name, production: target.production)
      role.assign_attributes(position: from.position, quantity: from.quantity, category: from.category, standing: from.standing,
                             starts_minute: later(from.starts_minute, target), ends_minute: later(from.ends_minute, target),
                             order_segment: segments[from.order_segment_id])
      # A spot kept for a show stays one. The show itself only goes along
      # when it is on during the linked date too; otherwise the linked date
      # keeps the show it has, or the spot waits for one.
      if from.show_spot?
        fits = from.guest_show && from.guest_show.date_and_time >= target.date_and_time && from.guest_show.date_and_time < (target.ends_at || target.date_and_time + 6.hours)
        role.guest_show = from.guest_show if fits
        role.show_spot = Role::SHOW_SPOT_NAMES.keys.first unless role.guest_show
      else
        role.assign_attributes(guest_show: nil, show_spot: nil)
      end
      role.fill_like(from)
      role.save!
    end
  end
end
