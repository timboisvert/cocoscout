# frozen_string_literal: true

# Superadmin's duplicate person finder: people who look entered twice. Two
# people are put together when they have the same email address, the same
# phone number, or the same name; anyone joined to either joins the group, so
# three records of one person come out as one group. Each group says why.
#
# It only finds. Merging is PersonMerge, one person at a time, and it refuses
# on its own terms.
#
#   DuplicatePeople.new.groups   # => [Group(people:, reasons:)], surest first
class DuplicatePeople
  Group = Struct.new(:people, :reasons, keyword_init: true) do
    # The same email or phone is close to certain; a name alone is a maybe.
    def sure? = (reasons & %i[email phone]).any?
  end

  REASON_WORDS = { email: "Same email address", phone: "Same phone number", name: "Same name" }.freeze
  # Shorter than this is an extension or a typo, not a number to match on.
  PHONE_DIGITS = 10
  MOST_GROUPS = 200

  def initialize(scope = Person.all)
    @scope = scope
  end

  def groups
    @groups ||= build
  end

  private

  def build
    parent = {}
    find = lambda do |id|
      id = parent[id] while parent[id] != id
      id
    end
    reasons = Hash.new { |hash, key| hash[key] = [] }

    matches.each do |reason, ids|
      ids.each { |id| parent[id] ||= id }
      root = find.call(ids.first)
      ids.drop(1).each { |id| parent[find.call(id)] = root }
      reasons[ids.first] << reason
    end
    return [] if parent.empty?

    clusters = parent.keys.group_by { |id| find.call(id) }
    why = Hash.new { |hash, key| hash[key] = [] }
    reasons.each { |id, list| why[find.call(id)].concat(list) }

    people = Person.where(id: parent.keys).includes(:user, :organizations).index_by(&:id)
    groups = clusters.filter_map do |root, ids|
      members = ids.filter_map { |id| people[id] }.sort_by { |person| [ person.user_id ? 0 : 1, person.created_at ] }
      next if members.size < 2

      Group.new(people: members, reasons: REASON_WORDS.keys & why[root])
    end
    groups.sort_by { |group| [ group.sure? ? 0 : 1, -group.people.size, group.people.first.name.to_s.downcase ] }.first(MOST_GROUPS)
  end

  # [[reason, [person ids]]] for every value more than one person has.
  def matches
    by(:email, "LOWER(TRIM(people.email))", "people.email IS NOT NULL AND TRIM(people.email) <> ''") +
      by(:phone, "RIGHT(REGEXP_REPLACE(people.phone, '\\D', '', 'g'), #{PHONE_DIGITS})",
         "LENGTH(REGEXP_REPLACE(COALESCE(people.phone, ''), '\\D', '', 'g')) >= #{PHONE_DIGITS}") +
      by(:name, "LOWER(REGEXP_REPLACE(TRIM(people.name), '\\s+', ' ', 'g'))", "people.name IS NOT NULL AND TRIM(people.name) <> ''")
  end

  def by(reason, expression, condition)
    @scope.where(condition).group(Arel.sql(expression)).having("COUNT(*) > 1")
          .pluck(Arel.sql("ARRAY_AGG(people.id ORDER BY people.id)")).map { |ids| [ reason, ids ] }
  end
end
