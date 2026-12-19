# frozen_string_literal: true

# What a sign-up's page shows (1.5.3): its dates down the left, each with how
# full it is or when it opens, and the chosen date's spots in order. Each row
# is a person in a spot, an open spot, or a spot held back.
class SignUpPage
  # A list too long to number spot by spot (an open list with no limit is one
  # spot holding everyone) shows its people in order and one row to add.
  LIST_CAPACITY = 50

  # A weekly sign-up has dates for months. The list shows about the next
  # month (and the last, when earlier dates are shown), never fewer than
  # four, and the rest behind Show more dates (Tim, 2026-12-19).
  NEAR = 35.days
  AT_LEAST = 4

  Row = Struct.new(:number, :kind, :slot, :registration, keyword_init: true) do
    def person = registration&.person
    def taken? = kind == :taken
  end

  attr_reader :form, :instance

  def initialize(form, instance_id: nil, earlier: false, more: false)
    @form = form
    @earlier = earlier
    @more = more
    all = form.sign_up_form_instances.joins(:show).includes(:show).where.not(status: "cancelled")
              .order("shows.date_and_time ASC, sign_up_form_instances.id ASC").to_a
    cutoff = Time.current.beginning_of_day
    @coming, @past = all.partition { |one| one.show.date_and_time >= cutoff || one.open? }
    @all = all
    @instance = all.find { |one| one.id.to_s == instance_id.to_s } if instance_id.present?
    @instance ||= @coming.find(&:open?) || @coming.first || @past.last
    @earlier ||= @instance && @past.include?(@instance)
  end

  # The dates in the list: those coming up, and the earlier ones when asked for.
  def dates = @earlier ? shown_past.reverse + shown_coming : shown_coming
  def earlier? = @earlier
  def more? = @more

  # How many dates Show more dates would add.
  def more_count
    (@coming.size - shown_coming.size) + (@earlier ? @past.size - shown_past.size : 0)
  end
  def earlier_count = @past.size
  def coming? = @coming.any?

  # "7 of 12", "7 of 8 · 2 held back", "7 signed up", or "Opens December 29".
  # The count is the public spots, the ones the form offers; spots held back
  # for the team are noted after it while any is still open (Tim,
  # 2026-12-19), so a held spot the team fills never reads "9 of 8".
  def date_note(one)
    return "Opens #{one.opens_at.strftime('%B %-d')}" if one.opens_at.present? && one.opens_at > Time.current && taken_counts[one.id].to_i.zero?

    capacity = capacities[one.id].to_i
    return "#{taken_counts[one.id].to_i} signed up" if capacity.zero? || capacity >= LIST_CAPACITY

    held_open = held_capacities[one.id].to_i - held_taken_counts[one.id].to_i
    note = "#{taken_counts[one.id].to_i - held_taken_counts[one.id].to_i} of #{capacity}"
    held_open.positive? ? "#{note} · #{held_open} held back" : note
  end

  # When the next date coming up opens, for the sign-up's pill when none is
  # open yet.
  def next_opening
    now = Time.current
    @coming.filter_map { |one| one.opens_at if one.opens_at.present? && one.opens_at > now }.min
  end

  # The words at the right of the date's heading.
  def closing_words
    return "" unless instance

    now = Time.current
    if instance.opens_at.present? && instance.opens_at > now
      "Opens #{instance.opens_at.strftime('%A, %B %-d at %-l:%M %p').squish}"
    elsif instance.closes_at.present? && instance.closes_at <= now
      "Closed"
    else
      self.class.closing_rule(form)
    end
  end

  def self.closing_rule(form)
    case form.closes_mode
    when "event_end" then "Closes when it ends"
    when "custom"
      hours = form.closes_offset_value.to_i
      unit = form.closes_offset_unit == "days" ? "day" : "hour"
      return "Closes when it starts" if hours.zero?

      "Closes #{hours.abs} #{unit.pluralize(hours.abs)} #{hours.positive? ? 'before' : 'after'} it starts"
    else "Closes when it starts"
    end
  end

  def rows
    return [] unless instance

    @rows ||= list? ? list_rows : spot_rows
  end

  # The spots on this date someone could be moved into.
  def open_slots = rows.reject(&:taken?).map(&:slot).uniq

  def people = rows.select(&:taken?).filter_map(&:person).uniq(&:id)

  # An open list: its people in the order they signed up, then one row to
  # add someone while there's room.
  def list? = form.slot_generation_mode == "open_list" || slots.any? { |slot| slot.capacity > LIST_CAPACITY }

  # How many more an open list takes (nil when it has no limit).
  def room_left
    left = slots.reject(&:is_held?).sum { |slot| slot.capacity - taken_in(slot).size }
    left > LIST_CAPACITY * 10 ? nil : left
  end

  private

  def shown_coming
    @shown_coming ||= near(@coming) { |one| one.show.date_and_time < Time.current + NEAR }
  end

  def shown_past
    @shown_past ||= near(@past, from_end: true) { |one| one.show.date_and_time >= Time.current - NEAR }
  end

  # The dates within about a month, at least AT_LEAST of them, and always
  # the chosen one.
  def near(list, from_end: false, &within)
    return list if @more

    picked = list.select(&within)
    picked = (from_end ? list.last(AT_LEAST) : list.first(AT_LEAST)) | picked if picked.size < AT_LEAST
    picked |= [ @instance ] if @instance && list.include?(@instance)
    list & picked
  end

  def slots
    @slots ||= instance.sign_up_slots.order(:position).includes(sign_up_registrations: [ :person, { answers: :question } ]).to_a
  end

  def taken_in(slot) = slot.sign_up_registrations.reject(&:cancelled?).sort_by(&:position)

  def spot_rows
    slots.flat_map do |slot|
      taken = taken_in(slot)
      rows = taken.map { |registration| Row.new(number: slot_number(slot), kind: :taken, slot: slot, registration: registration) }
      rows << Row.new(number: slot_number(slot), kind: slot.is_held? ? :held : :open, slot: slot) if taken.size < slot.capacity
      rows
    end
  end

  def list_rows
    taken = slots.flat_map { |slot| taken_in(slot).map { |registration| [ slot, registration ] } }
                 .sort_by { |slot, registration| [ registration.registered_at || registration.created_at, slot.position, registration.position ] }
    rows = taken.each_with_index.map { |(slot, registration), i| Row.new(number: (i + 1).to_s, kind: :taken, slot: slot, registration: registration) }
    free = slots.find { |slot| !slot.is_held? && taken_in(slot).size < slot.capacity }
    rows << Row.new(number: nil, kind: :open, slot: free) if free
    rows
  end

  def slot_number(slot) = slot.name.presence || slot.position.to_s

  def ids = @all.map(&:id)

  def taken_counts
    @taken_counts ||= SignUpRegistration.where.not(status: "cancelled").joins(:sign_up_slot)
                                        .where(sign_up_slots: { sign_up_form_instance_id: ids })
                                        .group("sign_up_slots.sign_up_form_instance_id").count
  end

  def capacities
    @capacities ||= SignUpSlot.where(sign_up_form_instance_id: ids, is_held: false).group(:sign_up_form_instance_id).sum(:capacity)
  end

  def held_capacities
    @held_capacities ||= SignUpSlot.where(sign_up_form_instance_id: ids, is_held: true).group(:sign_up_form_instance_id).sum(:capacity)
  end

  def held_taken_counts
    @held_taken_counts ||= SignUpRegistration.where.not(status: "cancelled").joins(:sign_up_slot)
                                             .where(sign_up_slots: { sign_up_form_instance_id: ids, is_held: true })
                                             .group("sign_up_slots.sign_up_form_instance_id").count
  end
end
