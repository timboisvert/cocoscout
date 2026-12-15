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
  PANEL_CREDITS = 4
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

  # A sentence with its full stop, and only one when it ends in a name that has its own ("M.A.S.T.E.R.M.I.N.D.S.").
  def self.stopped(sentence)
    sentence.to_s.end_with?(".") ? sentence.to_s : "#{sentence}."
  end

  def with_the_organization?
    roles.any? || next_date.present? || pool_productions.any?
  end

  # Their own credits, newest first, when they show credits on their profile.
  def credits
    return [] unless person.performance_credits_visible?

    # reorder: the association keeps its owner's order, and newest first is wanted here.
    @credits ||= person.performance_credits.reorder(year_start: :desc, position: :asc, id: :asc).limit(CREDITS_SHOWN).to_a
  end

  def skills
    return [] unless person.profile_skills_visible?

    @skills ||= person.profile_skills.pluck(:skill_name)
  end

  # The first video that plays in the page: their reel.
  def reel
    @reel ||= videos.first
  end

  # Every video of theirs that plays in the page, the reel first.
  def videos
    @videos ||= person.profile_videos.order(:position, :id).select(&:playable?)
  end

  # A few words about them, while they show it on their profile.
  def bio
    person.bio.to_s.strip.presence if person.bio_visible?
  end

  # Their photos after the main one.
  def more_photos
    @more_photos ||= person.profile_headshots.select { |photo| photo.image.attached? }
                           .reject { |photo| photo == person.primary_headshot }
  end

  # Their newest credits for a panel (ProfileCard::PANEL_CREDITS of them),
  # each with whether it was with this organization: a credit the
  # organization confirmed, for a show of its own.
  def panel_credits
    return [] unless person.performance_credits_visible?

    @panel_credits ||= begin
      newest = person.performance_credits.reorder(year_start: :desc, position: :asc, id: :asc).limit(PANEL_CREDITS).to_a
      ours = Production.where(id: newest.filter_map(&:production_id), organization_id: organization.id).pluck(:id)
      newest.map { |credit| [ credit, ours.include?(credit.production_id) ] }
    end
  end

  # How many credits, training entries, and skills they show on their profile.
  def profile_parts_count
    @profile_parts_count ||= (person.performance_credits_visible? ? person.performance_credits.count : 0) +
                             (person.training_credits_visible? ? person.training_credits.count : 0) +
                             skills.size
  end

  # Whether their page in the organization's Contacts opens (Manage::PeopleController#set_person's
  # rule): they are one of its people, or in one of its talent pools. Someone
  # who signed up to audition and was since removed is neither.
  def in_contacts?
    return @in_contacts if defined?(@in_contacts)

    @in_contacts = organization.people.exists?(id: person.id) || pool_productions.any?
  end

  # "since March" / "since March 2024": when their first date with the organization was.
  def first_date
    @first_date ||= past.minimum("shows.date_and_time")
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
