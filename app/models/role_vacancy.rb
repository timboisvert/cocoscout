class RoleVacancy < ApplicationRecord
  belongs_to :show
  belongs_to :role
  belongs_to :vacated_by, polymorphic: true, optional: true
  belongs_to :filled_by, class_name: "Person", optional: true
  belongs_to :closed_by, class_name: "User", optional: true
  belongs_to :created_by, class_name: "User", optional: true

  has_many :invitations, class_name: "RoleVacancyInvitation", dependent: :destroy
  has_many :role_vacancy_shows, dependent: :destroy
  has_many :affected_shows, through: :role_vacancy_shows, source: :show

  enum :status, {
    open: "open",
    finding_replacement: "finding_replacement",
    not_filling: "not_filling",
    filled: "filled",
    cancelled: "cancelled"
  }

  # Scopes for active (still in progress) vs closed vacancies
  scope :active, -> { where(status: %w[open finding_replacement]) }
  scope :closed, -> { where(status: %w[not_filling filled cancelled]) }
  scope :for_show, ->(show) { where(show: show) }

  # Over: the show has happened. Nobody steps into a role in a show that is
  # over, so the claim page and the invitees' home pages let it go (Tim,
  # 2026-11-07: claim invitations go away when the show happens).
  def past?
    show.date_and_time.present? && show.date_and_time < Time.current
  end

  validates :take_rule, inclusion: { in: %w[any same does] }, allow_nil: true
  validates :status, presence: true
  validates :role, presence: true

  # Delegate to role for convenience
  delegate :name, to: :role, prefix: true
  delegate :narrowed?, :eligible_members, :eligible?, to: :role

  # Invalidate production dashboard cache when vacancy changes

  # Send notification to team when vacancy is created
  after_commit :notify_team_of_creation, on: :create

  # Set by whoever creates several vacancies at once and sends the
  # production team one notice that names them all (VacancyController#confirm:
  # a performer giving up several acts), so each doesn't send its own.
  attr_accessor :noticed_together

  # Everything this vacancy's person can't make in the show that is still
  # open, this one included, in the lineup's order. On a show cast by acts, a
  # performer who gives up two acts leaves two vacancies, and the production
  # team sends them out together: they choose whether different people may
  # take different acts or one person takes all of them (taken_together), and
  # each invitation covers every one (Tim, 2026-12-12). A show role given up
  # with them (an MC) is among them. Just this one on a show cast by roles,
  # when nobody is named as having given it up, or once it is closed.
  def act_set
    @act_set ||= if active? && vacated_by_id.present? && show.act_based?
      RoleVacancy.in_lineup_order(show, RoleVacancy.active.where(show_id: show_id, vacated_by_type: vacated_by_type, vacated_by_id: vacated_by_id).includes(:role).to_a)
    else
      [ self ]
    end
  end

  def several?
    act_set.size > 1
  end

  # One person takes all of them: the production team's choice, kept on each
  # of the set's vacancies. Different people may take different acts unless
  # they chose otherwise.
  def together?
    several? && act_set.any?(&:taken_together)
  end

  # The ones this person gave up in the show that someone has already taken:
  # the vacancy page lists them beside the ones still open.
  def filled_siblings
    return [] unless vacated_by_id.present? && show.act_based?

    RoleVacancy.in_lineup_order(show, RoleVacancy.filled.where(show_id: show_id, vacated_by_type: vacated_by_type, vacated_by_id: vacated_by_id)
                                                  .where.not(id: id).includes(:role, :filled_by).to_a)
  end

  def self.in_lineup_order(show, vacancies)
    numbers = Role.lineup_numbers_for(show.available_roles.to_a)
    vacancies.sort_by { |vacancy| [ numbers[vacancy.role_id] || 0, vacancy.role&.position || 0, vacancy.id ] }
  end

  # "2 acts", or "2 assignments" when a show role is among them, and each by
  # name ("Act 2 · Fan Dance and Act 6 · Tassels"), for the pages and notices
  # that speak of several at once.
  def self.unit_for(show, vacancies)
    vacancies.map(&:role).compact.all? { |role| role.act?(show: show) } ? "act" : "assignment"
  end

  def self.how_many(show, vacancies)
    "#{vacancies.size} #{unit_for(show, vacancies).pluralize(vacancies.size)}"
  end

  def self.names(show, vacancies)
    numbers = Role.lineup_numbers_for(show.available_roles.to_a)
    vacancies.map { |vacancy| vacancy.role.display_name(number: numbers[vacancy.role_id], show: show) }.to_sentence
  end

  # One person claims several at once: all of them or none, and the
  # production team gets one notice that names them all. Locked first, so two
  # people claiming the last of them at once can't both have it. Returns false
  # when any of them was taken or closed in the meantime.
  def self.claim_several!(person, vacancies)
    vacancies = vacancies.sort_by(&:id)
    claimed = transaction do
      locked = vacancies.map(&:lock!)
      raise ActiveRecord::Rollback unless locked.all?(&:active?)

      locked.each do |vacancy|
        invitation = vacancy.invitations.find_or_create_by!(person: person)
        invitation.update!(claimed_at: Time.current)
        vacancy.fill!(person, notify: false)
      end
      true
    end
    return false unless claimed

    VacancyNotificationJob.perform_later(vacancies.map(&:id), "filled")
    true
  end

  def fill!(person, by: nil, notify: true)
    transaction do
      # An act taken earlier in the same claim may have given this date a
      # running order of its own, which moves this vacancy onto its copy
      reload
      # Get all shows in the linkage or just the primary show
      if show.linked?
        shows_to_update = show.event_linkage.shows.to_a
      else
        shows_to_update = [ show ]
      end

      shows_to_update.each do |affected_show|
        # Remove the old cast assignment for the person who vacated
        if vacated_by.present?
          affected_show.show_person_role_assignments
              .where(role_id: role_id, assignable_type: vacated_by_type, assignable_id: vacated_by_id)
              .destroy_all
        end

        # Create a new cast assignment for the person filling the vacancy
        affected_show.show_person_role_assignments.create!(
          role: role,
          assignable: person
        )

        # Unmark the show as finalized since the cast changed
        affected_show.update!(casting_finalized_at: nil)
      end

      # An act takes the name of what its new performer does, on this date
      Replacement.new(self).take!(person) if take_rule.present?

      # Update the vacancy status
      update!(
        status: :filled,
        filled_by: person,
        filled_at: Time.current,
        closed_at: Time.current,
        closed_by: by
      )
    end

    # Notify team after the transaction completes
    VacancyNotificationJob.perform_later(id, "filled") if notify
  end

  def cancel!(by: nil)
    update!(
      status: :cancelled,
      closed_at: Time.current,
      closed_by: by
    )
  end

  def mark_not_filling!(by: nil)
    update!(
      status: :not_filling,
      closed_at: Time.current,
      closed_by: by
    )
  end

  def mark_finding_replacement!
    update!(status: :finding_replacement) if open?
  end

  # Reclaim the vacancy - person who created it can now make it after all
  def reclaim!(by: nil)
    # Can reclaim if not already filled or cancelled
    # This includes: open, finding_replacement, and not_filling statuses
    return false if filled? || cancelled?

    transaction do
      # For linked shows, the assignment was kept throughout - nothing to restore
      # For non-linked shows, the assignment was removed and needs to be recreated
      unless show.linked?
        # Restore the assignment if it was a Person
        if vacated_by.present?
          show.show_person_role_assignments.find_or_create_by!(
            role: role,
            assignable: vacated_by
          )
        end
      end

      # Note: For linked shows (affected_shows), we do NOT create assignments here
      # because the person was never removed from the cast. Each show has its own
      # role records, so we can't use this vacancy's role_id on other shows anyway.

      # Cancel the vacancy
      update!(
        status: :cancelled,
        closed_at: Time.current,
        closed_by: by
      )
    end

    # Notify team that the vacancy was reclaimed
    VacancyNotificationJob.perform_later(id, "reclaimed")
    true
  end

  def can_invite?(person)
    active? && !invitations.exists?(person: person)
  end

  # Check if vacancy is still active (in progress)
  def active?
    open? || finding_replacement?
  end

  def pending_invitations
    invitations.pending
  end

  def claimed_invitation
    invitations.claimed.first
  end

  private

  def notify_team_of_creation
    return if noticed_together

    # Don't notify for vacancies on past shows
    return if show&.date_and_time && show.date_and_time < Time.current

    VacancyNotificationJob.perform_later(id, "created")
  end
end
