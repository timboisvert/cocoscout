# frozen_string_literal: true

# Who to choose from for one spot on a date: a population (the production's
# pools, one pool, whoever signed up, or everyone in Contacts), what they do,
# and a name, with who can make the date first. What's chosen narrows the
# list; nothing here stops anyone being cast (RoleFill, CastingConflicts).
class CastingChoices
  MOST = 60

  Choice = Struct.new(:person, :does, :past, :answers, :state, :free_dates, :note, :busy, :already, keyword_init: true) do
    def available? = state == :available
    def unavailable? = state == :unavailable
  end

  attr_reader :show, :role, :from, :does, :query

  # pools: the ones whoever is casting can see. from, does, and query are what
  # the list's own fields sent, and a spot just pressed sends none of them:
  # it opens on kept, what this person last chose for the production
  # ({"from" =>, "does" =>}), so choosing someone doesn't undo the filters
  # (Ronnie, 2026-12-19: "I would have to click through the filters over and
  # over again"). A spot kept for chosen people still opens on them, and a
  # spot with its own "what they do" on that. "Only show available" is kept
  # for the same date only ("show" =>, "available" =>): another date opens
  # on what its own people answered, so a date nobody was asked about never
  # opens on an empty list.
  def initialize(show:, role:, pools:, applications:, misses: false, from: nil, does: nil, query: nil, available: nil, kept: {})
    @show = show
    @role = role
    @production = show.production
    @organization = @production.organization
    @pools = pools
    @applications = applications
    @misses = misses
    kept = kept.to_h
    choosable = sources.flat_map(&:last).map(&:last)
    @from = from.presence_in(choosable) || (kept["from"].presence_in(choosable) unless role.restricted?) || first_source
    @does = if !does.nil?
      does.to_s
    elsif role.fill_rule == RoleFill::DOES
      "fits"
    else
      kept["does"].to_s.presence_in(doings.map(&:last)) || ""
    end
    @query = query.to_s.squish
    @available = available.nil? && kept["show"] == show.id ? { "1" => true, "0" => false }[kept["available"]] : available
  end

  # "Only show available": people who said they can make this date. Until
  # it's switched by hand it is on when anyone here has said so, and off when
  # nobody has (a date nobody was asked about would show an empty list).
  def only_available?
    return @available unless @available.nil?

    @only_available = everyone.any?(&:available?) if @only_available.nil?
    @only_available
  end

  # For a select: the plain ones, then every pool with someone in it by name.
  # [[nil, [["This production's pools", "pools"], ...]], ["Talent pools", [...]], ...]
  def sources
    @sources ||= begin
      plain = []
      plain << [ "The people chosen for this", "chosen" ] if role.restricted?
      plain << [ "This production’s pools", "pools" ]
      plain << [ "Signed up for this date", "signed_up" ] if signed_up_ids.any?
      plain << [ "Everyone in Contacts", "contacts" ]
      filled = TalentPoolMembership.where(talent_pool_id: @pools.map(&:id), member_type: "Person").distinct.pluck(:talent_pool_id).to_set
      own, shared = @pools.select { |pool| filled.include?(pool.id) }.sort_by { |pool| pool.display_name.downcase }.partition(&:own?)
      named = ->(pools) { pools.map { |pool| [ pool.display_name, "pool-#{pool.id}" ] } }
      [ [ nil, plain ], [ "Talent pools", named.call(shared) ], [ "One production’s own people", named.call(own) ] ].reject { |_, list| list.empty? }
    end
  end

  # [["Anything", ""], ["Stand-up or Clown", "fits"], ["Burlesque", "12"], ...]
  def doings
    labels = @organization.casting_labels.does.by_name.to_a
    fits = role.fill_rule == RoleFill::DOES ? role.casting_labels.to_a : []
    list = [ [ "Anything", "" ] ]
    list << [ fits.map(&:name).sort.to_sentence(two_words_connector: " or ", last_word_connector: ", or "), "fits" ] if fits.any?
    list + (fits.one? ? labels - fits : labels).map { |label| [ label.name, label.id.to_s ] }
  end

  def people = @people ||= ranked.first(MOST)
  def more? = ranked.size > MOST
  def hidden = only_available? ? everyone.count { |choice| !choice.available? } : 0

  # Whether "What they do" keeps to who can fill it, or to one kind of act.
  def narrowed_by_does? = does.present?

  # One person, for their card.
  def self.for_person(person, **rest)
    choices = new(**rest)
    choices.send(:dress, choices.send(:choices_for, [ person ])).first
  end

  private

  def first_source
    return "chosen" if role.restricted?
    return "signed_up" if show.effective_casting_source == "sign_up" && signed_up_ids.any?
    return "contacts" if show.effective_casting_source == "manual"

    "pools"
  end

  def signed_up_ids = @signed_up_ids ||= show.sign_up_registrations.filter_map(&:person_id).uniq

  def population
    case from
    when "chosen" then Person.where(id: role.fill_person_ids)
    when "pools" then @production.cast_from_people
    when "signed_up" then Person.where(id: signed_up_ids)
    when "contacts" then @organization.people.where(archived_at: nil)
    else Person.where(id: TalentPoolMembership.where(member_type: "Person", talent_pool_id: from.delete_prefix("pool-").to_i).select(:member_id))
    end
  end

  def everyone
    @everyone ||= begin
      people = population.where.not(id: here_already)
      labels = does == "fits" ? role.fill_label_ids : [ does.to_i ].reject(&:zero?)
      people = people.where(id: PersonCastingLabel.where(casting_label_id: labels).select(:person_id)) if labels.any?
      query.split.each { |word| people = people.where("people.name ILIKE ?", "%#{Person.sanitize_sql_like(word)}%") }
      choices_for(people.to_a.uniq)
    end
  end

  # Who can make it first, then who hasn't said, A to Z in each.
  def ranked
    @ranked ||= begin
      list = only_available? ? everyone.select(&:available?) : everyone
      list = list.sort_by { |choice| [ rank(choice), choice.person.name.downcase ] }
      dress(list.first(MOST)) + list.drop(MOST)
    end
  end

  def rank(choice)
    return 5 if choice.unavailable?
    return 4 if choice.busy
    return 3 if choice.already && !show.act_based?
    return 2 unless choice.available?

    choice.free_dates ? 1 : 0
  end

  def here_already = @here_already ||= show.show_person_role_assignments.where(role_id: role.id, assignable_type: "Person").pluck(:assignable_id)

  # Enough to put them in order. What the rows say besides is looked up for
  # the ones shown (dress).
  def choices_for(people)
    answers = ShowAvailability.where(show_id: dates.map(&:id), available_entity_type: "Person", available_entity_id: people.map(&:id)).to_a.group_by(&:available_entity_id)
    busy = CastingConflicts.busy_map(show: show, members: people)
    parts = show.show_person_role_assignments.where(assignable_type: "Person", assignable_id: people.map(&:id)).includes(:role).group_by(&:assignable_id)
    people.map do |person|
      here = answers[person.id]&.find { |answer| answer.show_id == show.id }
      free = Array(answers[person.id]).count(&:available?)
      overlap = busy["Person_#{person.id}"]&.find(&:overlap?)
      Choice.new(person: person, state: here && (here.available? ? :available : (:unavailable if here.unavailable?)), note: here&.note.presence,
                 free_dates: (free if dates.many? && here&.available? && free < dates.size), busy: overlap&.message, already: parts[person.id]&.map(&:role))
    end
  end

  def dress(list)
    people = list.map(&:person)
    ActiveRecord::Associations::Preloader.new(records: people, associations: { profile_headshots: { image_attachment: :blob } }).call
    ids = people.map(&:id)
    does = CastingLabels.new(@organization).names_by_person(ids, CastingLabel::DOES)
    history = CastingHistory.new(@organization, ids, misses: @misses)
    answers = @applications.shown(ids)
    list.each do |choice|
      choice.does = does[choice.person.id] || []
      choice.past = history.for(choice.person)
      choice.answers = answers[choice.person.id] || []
    end
  end

  # This date, with the dates linked to it.
  def dates = @dates ||= [ show, *(show.linked? ? show.linked_shows.to_a : []) ]
end
