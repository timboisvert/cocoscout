# frozen_string_literal: true

# What people do and what they're good for, as one organization's team sets
# them, with the pools that fill themselves kept in step.
class CastingLabels
  def initialize(organization)
    @organization = organization
  end

  # One person's two lists, as given. A list left nil stays as it is.
  def set!(person, does: nil, good_for: nil)
    changing do
      { CastingLabel::DOES => does, CastingLabel::GOOD_FOR => good_for }.each do |kind, names|
        next if names.nil?

        wanted = CastingLabel.named(@organization, kind, names).pluck(:id)
        had = PersonCastingLabel.joins(:casting_label).where(person: person, casting_labels: { organization_id: @organization.id, kind: kind })
        had.where.not(casting_label_id: wanted).destroy_all
        (wanted - had.pluck(:casting_label_id)).each { |id| PersonCastingLabel.create!(casting_label_id: id, person: person) }
      end
    end
  end

  # Several people at once: what's chosen is added, and nothing is taken away.
  def add!(people, does: [], good_for: [])
    changing do
      labels = CastingLabel.named(@organization, CastingLabel::DOES, does).to_a + CastingLabel.named(@organization, CastingLabel::GOOD_FOR, good_for).to_a
      people.each { |person| labels.each { |label| PersonCastingLabel.find_or_create_by!(casting_label: label, person: person) } }
    end
  end

  # Someone who is no longer in the organization's Contacts.
  def forget!(person)
    CastingNote.where(organization: @organization, person: person).destroy_all
    changing { PersonCastingLabel.joins(:casting_label).where(person: person, casting_labels: { organization_id: @organization.id }).destroy_all }
  end

  # The two lists as the organization wants them: renamed, added to, and with
  # the entries named in :remove gone from everyone who had them.
  def rewrite_lists!(changes)
    changing do
      labels = @organization.casting_labels
      labels.where(id: changes[:remove]).destroy_all
      (changes[:names] || {}).each { |id, name| labels.find_by(id: id)&.update!(name: name) }
      (changes[:new_names] || {}).each do |kind, names|
        Array(names).compact_blank.each { |name| labels.create!(kind: kind, name: name) }
      end
    end
  end

  # { person_id => ["Burlesque", "Host"] }
  def names_by_person(people, kind)
    PersonCastingLabel.joins(:casting_label)
                      .where(person_id: people, casting_labels: { organization_id: @organization.id, kind: kind })
                      .order(Arel.sql("lower(casting_labels.name)"))
                      .pluck(:person_id, "casting_labels.name").group_by(&:first).transform_values { |rows| rows.map(&:last) }
  end

  # What someone seems to do, from their own profile's skills and from the
  # roles and acts they've been cast in here, that isn't set yet. A manager
  # accepts it; nothing is set from it on its own. "Good for" is the team's
  # own judgment, so it's never suggested.
  def suggested_does(person)
    said = person.profile_skills.pluck(:skill_name)
    said += ShowPersonRoleAssignment.joins(:role, show: :production)
                                    .where(assignable_type: "Person", assignable_id: person.id, productions: { organization_id: @organization.id })
                                    .distinct.pluck("roles.name")
    said = said.compact.map { |words| " #{plain(words)} " }
    had = names_by_person([ person.id ], CastingLabel::DOES)[person.id] || []
    (CastingLabel.choices(@organization, CastingLabel::DOES) - had).select do |name|
      word = plain(name)
      word.present? && said.any? { |words| words.include?(" #{word} ") }
    end
  end

  private

  def plain(words) = words.to_s.downcase.tr("-", " ").gsub(/[^a-z0-9 ]/, " ").squish

  def changing
    PersonCastingLabel.transaction { yield }
    TalentPoolFill.refill_for(@organization)
  end
end
