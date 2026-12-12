class RoleVacancyInvitation < ApplicationRecord
  belongs_to :role_vacancy
  belongs_to :person

  before_create :generate_token
  before_create :set_invited_at

  scope :pending, -> { where(claimed_at: nil, declined_at: nil) }
  scope :claimed, -> { where.not(claimed_at: nil) }
  scope :declined, -> { where.not(declined_at: nil) }
  # Still worth showing the invitee: not claimed, and the vacancy is still
  # active (open, or finding_replacement once invitations are out, which is
  # the state every invited vacancy is in).
  # Gone once the show has happened (RoleVacancy#past?).
  scope :unresolved, -> { joins(role_vacancy: :show).where(claimed_at: nil).merge(RoleVacancy.active).where("shows.date_and_time >= ?", Time.current) }

  validates :token, uniqueness: true, allow_nil: true

  delegate :role, :show, to: :role_vacancy

  def claimed?
    claimed_at.present?
  end

  def declined?
    declined_at.present?
  end

  def pending?
    claimed_at.nil? && declined_at.nil?
  end

  def claim!
    return false if claimed?
    return false unless role_vacancy.active?

    transaction do
      update!(claimed_at: Time.current)
      role_vacancy.fill!(person)
    end

    true
  end

  def decline!
    return false if claimed?
    return false if declined?

    update!(declined_at: Time.current)
    true
  end

  # What this invitation lets its person claim: its own vacancy, or, for
  # several acts one person gave up (RoleVacancy#act_set; Tim, 2026-12-12),
  # every open one this person is invited to, or every open one when they go
  # to one person. Nothing once it can't be claimed.
  def offered_vacancies
    return [] unless can_claim?

    acts = role_vacancy.act_set
    return [ role_vacancy ] unless acts.size > 1
    return acts if role_vacancy.together?

    invited = RoleVacancyInvitation.where(person_id: person_id, role_vacancy_id: acts.map(&:id), claimed_at: nil).pluck(:role_vacancy_id).to_set
    acts.select { |act| invited.include?(act.id) }
  end

  # Another invitation this person can still claim among the acts given up
  # with this one (the same show, the same person giving them up), for when
  # this one's act is taken or closed.
  def claimable_sibling
    vacancy = role_vacancy
    return nil unless vacancy.vacated_by_id.present? && vacancy.show.act_based? && !vacancy.past?

    RoleVacancyInvitation.joins(:role_vacancy).merge(RoleVacancy.active)
                         .where(person_id: person_id, claimed_at: nil,
                                role_vacancies: { show_id: vacancy.show_id, vacated_by_type: vacancy.vacated_by_type, vacated_by_id: vacancy.vacated_by_id })
                         .where.not(id: id).order(:id).first
  end

  # Declining an invitation to several acts declines it for all of them.
  def decline_all!
    acts = role_vacancy.act_set
    return decline! unless acts.size > 1
    return false if claimed?

    RoleVacancyInvitation.pending.where(person_id: person_id, role_vacancy_id: acts.map(&:id)).update_all(declined_at: Time.current, updated_at: Time.current)
    true
  end

  # Filled or closed, or the show has happened.
  def expired?
    !role_vacancy.active? || role_vacancy.past?
  end

  # Can still claim if declined but vacancy is still open, and the show is ahead.
  def can_claim?
    !claimed? && role_vacancy.active? && !role_vacancy.past?
  end

  private

  def generate_token
    self.token = SecureRandom.urlsafe_base64(32)
  end

  def set_invited_at
    self.invited_at ||= Time.current
  end
end
