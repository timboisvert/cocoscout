# frozen_string_literal: true

# What an organization's team sees of a person at a glance: the card that
# opens from a name or a headshot wherever a person appears (Profile refresh,
# piece 3). Two halves: what this organization knows from its own casting
# (the dates they worked, in which roles, and the talent pools they are in),
# and what the person says about themself on their profile.
#
# Nothing the person switched off on their profile is shown from it: credits
# and skills each follow their own "Show on profile" switch. The headshot,
# résumé, and videos are what a person's page in Contacts already shows.
class ProfileCard
  # Rehearsals and meetings are not dates anybody was cast for an audience.
  NOT_COUNTED = %w[rehearsal meeting].freeze
  ROLES_NAMED = 3
  CREDITS_SHOWN = 3
  SKILLS_SHOWN = 8
  POOLS_NAMED = 3

  attr_reader :person, :organization

  def initialize(person, organization:)
    @person = person
    @organization = organization
  end

  # "Comic and host · Chicago"
  def headline
    [ person.headline, person.city ].compact_blank.join(" · ").presence
  end

  # [["Host", 31], ["Performer", 4]]: the dates already played, by role, most first.
  def roles
    @roles ||= past.joins(:role).group("roles.name").distinct.count("shows.id")
                   .sort_by { |name, count| [ -count, name.to_s ] }
  end

  # "31 dates as Host, 4 as Performer, and 2 in other roles"
  def roles_sentence
    return if roles.empty?

    named = roles.first(ROLES_NAMED).each_with_index.map do |(name, count), index|
      index.zero? ? "#{count} #{'date'.pluralize(count)} as #{name}" : "#{count} as #{name}"
    end
    others = roles.drop(ROLES_NAMED).sum { |_, count| count }
    named << "#{others} in other roles" if others.positive?
    named.to_sentence
  end

  def most_recent_date
    @most_recent_date ||= past.maximum("shows.date_and_time")
  end

  def next_date
    @next_date ||= dates.where("shows.date_and_time >= ?", Time.current).minimum("shows.date_and_time")
  end

  # The productions whose talent pool they are in, by name.
  def pool_productions
    @pool_productions ||= Production.where(organization_id: organization.id)
                                    .where(id: person.talent_pools.select(:production_id))
                                    .order(:name).pluck(:name)
  end

  # "In the talent pool for Friday Showcase" / "In the talent pools for A, B, C, and 2 more"
  def pools_sentence
    return if pool_productions.empty?

    names = pool_productions.first(POOLS_NAMED)
    more = pool_productions.size - names.size
    names << "#{more} more" if more.positive?
    "In the talent #{'pool'.pluralize(pool_productions.size)} for #{names.to_sentence}"
  end

  def with_the_organization?
    roles.any? || next_date.present? || pool_productions.any?
  end

  # Their own credits, newest first, when they show credits on their profile.
  def credits
    return [] unless person.performance_credits_visible?

    @credits ||= person.performance_credits.order(year_start: :desc, position: :asc).limit(CREDITS_SHOWN).to_a
  end

  def skills
    return [] unless person.profile_skills_visible?

    @skills ||= person.profile_skills.order(:category, :skill_name).pluck(:skill_name)
  end

  # The first video that plays in the page: their reel.
  def reel
    @reel ||= person.profile_videos.order(:position, :id).detect(&:playable?)
  end

  def resume
    @resume ||= person.profile_resumes.select { |file| file.file.attached? }
                      .min_by { |file| [ file.is_primary ? 0 : 1, file.position.to_i, file.id ] }
  end

  private

  # Every date this organization cast them on, canceled ones aside.
  def dates
    ShowPersonRoleAssignment.where(assignable_type: "Person", assignable_id: person.id)
                            .joins(show: :production)
                            .where(productions: { organization_id: organization.id }, shows: { canceled: false })
                            .where.not(shows: { event_type: NOT_COUNTED })
  end

  def past
    dates.where("shows.date_and_time < ?", Time.current)
  end
end
