# frozen_string_literal: true

# What a change to a sign-up's settings would do to the people signed up for
# its dates coming up (1.5.3), so Settings can ask before it takes a spot.
# Earlier dates are never changed.
class SignUpChange
  Losing = Struct.new(:registration, :show, keyword_init: true) do
    def name = registration.display_name
  end

  def initialize(form)
    @form = form
  end

  def coming_instances
    @form.sign_up_form_instances.joins(:show).where("shows.date_and_time >= ?", Time.current).where.not(status: "cancelled")
  end

  # How many are signed up for the dates coming up.
  def taken_on_coming
    SignUpRegistration.where.not(status: "cancelled").joins(:sign_up_slot)
                      .where(sign_up_slots: { sign_up_form_instance_id: coming_instances.select(:id) }).count
  end

  # Who is in a spot the form's new number of spots leaves out, with the
  # form's unsaved settings.
  def losing_spots
    service = SlotManagementService.new(@form)
    coming_instances.includes(:show, sign_up_slots: { sign_up_registrations: :person }).flat_map do |instance|
      template = service.build_slot_template(show: instance.show)
      slots = instance.sign_up_slots.sort_by(&:position)
      gone = slots.drop(template.size).flat_map { |slot| slot.sign_up_registrations.reject(&:cancelled?) }
      # And whoever a kept spot no longer has room for: an open list made
      # "Up to 20" keeps its first 20.
      over = slots.first(template.size).each_with_index.flat_map do |slot, i|
        slot.sign_up_registrations.reject(&:cancelled?).sort_by { |r| [ r.created_at, r.id ] }.drop(template[i][:capacity].to_i)
      end
      (gone + over).map { |registration| Losing.new(registration: registration, show: instance.show) }
    end
  end
end
