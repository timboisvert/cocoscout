# frozen_string_literal: true

class SignUpSlot < ApplicationRecord
  belongs_to :sign_up_form
  belongs_to :sign_up_form_instance, optional: true

  has_many :sign_up_registrations, -> { order(:position) }, dependent: :destroy
  has_many :people, through: :sign_up_registrations

  validates :position, presence: true, numericality: { greater_than: 0 }
  validates :capacity, numericality: { greater_than: 0 }

  scope :available, -> { where(is_held: false) }
  scope :held, -> { where(is_held: true) }
  scope :direct, -> { where(sign_up_form_instance: nil) }

  # A spot with a name or a time keeps it; one that is only a number (or
  # has none) is "Spot 3".
  def display_name
    name.to_s.strip.match?(/\A(Slot )?\d*\z/) ? "Spot #{position}" : name
  end

  def available?
    return false if is_held?
    active_registrations_count < capacity
  end

  def active_registrations_count
    return @active_registrations_count if defined?(@active_registrations_count)

    # Use loaded association if available to avoid N+1 queries
    @active_registrations_count = if sign_up_registrations.loaded?
      sign_up_registrations.count { |r| r.status != "cancelled" }
    else
      sign_up_registrations.where.not(status: "cancelled").count
    end
  end

  def spots_remaining
    [ capacity - active_registrations_count, 0 ].max
  end

  def full?
    active_registrations_count >= capacity
  end

  # Register a person for this slot. held_ok: the team gives a spot that's
  # held back. (guest_name and guest_email stay until the performer's pages
  # stop sending them: nobody signs up without an account since 1.5.3.)
  def register!(person: nil, guest_name: nil, guest_email: nil, held_ok: false)
    raise "That spot is held back." if is_held? && !held_ok
    raise "That spot is taken." if full?
    raise "Must provide person or guest info" if person.nil? && guest_name.blank?

    # Add person to the organization if not already a member
    if person.present?
      organization = sign_up_form.production.organization
      unless person.organizations.include?(organization)
        person.organizations << organization
      end
    end

    next_position = (sign_up_registrations.maximum(:position) || 0) + 1

    registration = sign_up_registrations.create!(
      person: person,
      guest_name: guest_name,
      guest_email: guest_email,
      position: next_position,
      status: "confirmed",
      registered_at: Time.current
    )

    # Notify production team if enabled
    SignUpRegistrationNotificationJob.perform_later(registration.id)

    # Notify the registrant
    SignUpRegistrantNotificationJob.perform_later(registration.id, :confirmation)

    registration
  end

  def hold!(reason: nil)
    update!(is_held: true, held_reason: reason)
  end

  def release!
    update!(is_held: false, held_reason: nil)
  end
end
