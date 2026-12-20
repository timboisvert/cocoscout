# frozen_string_literal: true

# Superadmin's "merge this person into that one": one person entered twice.
# What the person merged away did moves to the person kept, and then the
# merged-away person is deleted.
#
# Deleting a person deletes or strands everything else that names them, so
# the merge never deletes anything it didn't account for. After the moves it
# looks at every column in the database that can name a person. Rows left in
# the merged-away person's own profile (headshots, résumés, credits) go with
# them. A row left anywhere else (pay, tax forms, contracts, staff hours,
# course registrations, or a table added after this was written) refuses the
# merge: nothing is changed, and the refusal lists what was in the way.
#
#   PersonMerge.new(source, into: target).call   # raises PersonMerge::Refused
class PersonMerge
  class Refused < StandardError; end

  # [table, id column, type column for a two-part reference]. Each row moves
  # to the person kept. A row that would repeat one the kept person already
  # has (both answered availability for the same show) is dropped, and the
  # kept person's own stays.
  MOVES = [
    [ "audition_requests", "requestable_id", "requestable_type" ],
    [ "auditions", "auditionable_id", "auditionable_type" ],
    [ "audition_session_availabilities", "available_entity_id", "available_entity_type" ],
    [ "cast_assignment_stages", "assignable_id", "assignable_type" ],
    [ "audition_decisions", "person_id", nil ],
    [ "casting_table_members", "memberable_id", "memberable_type" ],
    [ "casting_table_draft_assignments", "assignable_id", "assignable_type" ],
    [ "show_person_role_assignments", "assignable_id", "assignable_type" ],
    [ "show_person_role_assignments", "person_id", nil ],
    [ "show_cast_notifications", "assignable_id", "assignable_type" ],
    [ "show_availabilities", "available_entity_id", "available_entity_type" ],
    [ "questionnaire_invitations", "invitee_id", "invitee_type" ],
    [ "questionnaire_responses", "respondent_id", "respondent_type" ],
    [ "sign_up_registrations", "person_id", nil ],
    [ "role_vacancy_invitations", "person_id", nil ],
    [ "role_vacancies", "vacated_by_id", "vacated_by_type" ],
    [ "role_vacancies", "filled_by_id", nil ],
    [ "shift_vacancy_invitations", "person_id", nil ],
    [ "shift_vacancies", "vacated_by_id", nil ],
    [ "shift_vacancies", "filled_by_id", nil ],
    [ "person_casting_labels", "person_id", nil ],
    [ "casting_notes", "person_id", nil ],
    [ "talent_pool_left_outs", "person_id", nil ],
    [ "production_left_outs", "person_id", nil ],
    [ "show_change_notices", "person_id", nil ],
    [ "people", "signed_up_from_person_id", nil ],
    [ "profile_inquiries", "person_id", nil ],
    [ "profile_hidden_dates", "person_id", nil ],
    [ "outside_show_people", "person_id", nil ],
    [ "outside_shows", "added_by_person_id", nil ],
    [ "message_recipients", "recipient_id", "recipient_type" ],
    [ "email_logs", "recipient_entity_id", "recipient_entity_type" ]
  ].freeze

  # The merged-away person's own profile. It is deleted with them; the kept
  # person's profile is the one that stays.
  GOES_WITH_THE_PROFILE = %w[
    profile_headshots profile_resumes profile_skills profile_videos
    performance_credits performance_sections training_credits socials
    active_storage_attachments action_text_rich_texts short_links
  ].freeze

  # Columns that name a person and follow neither naming rule below.
  OTHER_PERSON_COLUMNS = [
    [ "role_vacancies", "filled_by_id", nil ],
    [ "shift_vacancies", "vacated_by_id", nil ],
    [ "shift_vacancies", "filled_by_id", nil ]
  ].freeze

  def initialize(source, into:)
    @source = source
    @target = into
  end

  def call
    raise Refused, "A person can't be merged into themselves." if @source == @target

    ActiveRecord::Base.transaction do
      move_memberships
      MOVES.each { |table, id_column, type_column| move(table, id_column, type_column) }
      move_account
      refuse_if_anything_is_left
      @source.reload.destroy!
    end
    # Both sets of "what they do" are one person's now.
    @target.organizations.each { |organization| TalentPoolFill.refill_for(organization) }
    @target
  end

  # Every column in the database that can name a person: person_id and
  # anything_person_id, a foreign key to people, and the id half of a
  # two-part reference. Read from the database itself, so a table added later
  # is covered (and refuses the merge until it is added to MOVES).
  def self.person_columns
    connection = ActiveRecord::Base.connection
    found = OTHER_PERSON_COLUMNS.dup
    connection.tables.each do |table|
      next if table == "people"

      columns = connection.columns(table).index_by(&:name)
      columns.each_key do |name|
        found << [ table, name, nil ] if name == "person_id" || name.end_with?("_person_id")
        next unless name.end_with?("_type")

        id_column = name.delete_suffix("_type") + "_id"
        found << [ table, id_column, name ] if columns[id_column]&.type == :integer
      end
      connection.foreign_keys(table).each do |key|
        found << [ table, key.column, nil ] if key.to_table == "people" && !columns.key?(key.column.delete_suffix("_id") + "_type")
      end
    end
    found.uniq
  end

  private

  def connection
    ActiveRecord::Base.connection
  end

  # Talent pools, organizations, and role eligibility: the kept
  # person joins whatever they aren't in already, and the merged-away
  # person's own memberships are then removed.
  def move_memberships
    @source.talent_pool_memberships.each do |membership|
      membership.update!(member: @target) unless @target.talent_pool_memberships.exists?(talent_pool_id: membership.talent_pool_id)
    end
    @source.organizations.each do |organization|
      @target.organizations << organization unless @target.organizations.include?(organization)
    end
    @source.role_eligibilities.each do |eligibility|
      eligibility.update!(member: @target) unless @target.role_eligibilities.exists?(role_id: eligibility.role_id)
    end

    # Two notes from one organization become one, with the words of both.
    @source.casting_notes.each do |note|
      kept = @target.casting_notes.find_by(organization_id: note.organization_id)
      kept&.update!(body: [ kept.body, note.body ].uniq.join("\n\n").truncate(CastingNote::LONGEST))
    end

    @source.reload
    @source.talent_pool_memberships.destroy_all
    @source.role_eligibilities.destroy_all
    @source.organizations.clear
  end

  def move(table, id_column, type_column)
    quoted = connection.quote_table_name(table)
    rows = Arel::Table.new(table)
    connection.select_values(rows.project(rows[:id]).where(naming(rows, @source, id_column, type_column))).each do |id|
      # Its own savepoint: a row that can't move doesn't undo the ones that did.
      ActiveRecord::Base.transaction(requires_new: true) do
        connection.update("UPDATE #{quoted} SET #{connection.quote_column_name(id_column)} = #{@target.id.to_i} WHERE id = #{id.to_i}")
      end
    rescue ActiveRecord::RecordNotUnique
      drop(table, id)
    end
  end

  # A row the kept person already has the like of. Removed the way the app
  # removes one, so whatever hangs off it goes too.
  def drop(table, id)
    model = table.classify.safe_constantize
    if model && model < ActiveRecord::Base
      model.unscoped.find_by(id: id)&.destroy!
    else
      connection.delete("DELETE FROM #{connection.quote_table_name(table)} WHERE id = #{id.to_i}")
    end
  end

  # The account. Two profiles of one account: the account stays, and its
  # default profile becomes the kept one if it was the one merged away. Only
  # the merged-away person has an account: it becomes the kept person's.
  # Each has their own: refused, since one of the two accounts would be left
  # with no profile and nobody chose which sign-in address survives.
  def move_account
    account = @source.user
    return if account.nil?

    if @target.user.nil?
      @source.update_column(:user_id, nil)
      @target.update!(user: account)
    elsif @target.user != account
      raise Refused, "#{@source.name} and #{@target.name} each have their own account " \
                     "(#{account.email_address} and #{@target.user.email_address}). " \
                     "A merge can't join two accounts. Nothing was changed."
    end

    account.update!(default_person: @target) if account.default_person_id == @source.id
  end

  def refuse_if_anything_is_left
    left = self.class.person_columns.filter_map do |table, id_column, type_column|
      next if GOES_WITH_THE_PROFILE.include?(table)
      # The merged-away person's own account link was settled in move_account.
      next if table == "users" && id_column == "user_id"

      rows = Arel::Table.new(table)
      count = connection.select_value(rows.project(Arel.star.count).where(naming(rows, @source, id_column, type_column))).to_i
      [ table, count ] if count.positive?
    end
    return if left.empty?

    counts = left.group_by(&:first).map do |table, rows|
      count = rows.sum(&:last)
      "#{count} #{table.humanize.downcase.then { |words| count == 1 ? words.singularize : words }}"
    end
    raise Refused, "#{@source.name} has records a merge can't move, and deleting #{@source.name} would delete or strand them: " \
                   "#{counts.sort.to_sentence}. Nothing was changed."
  end

  # The SQL condition for "this row names this person".
  # The rows of a table that name the person, as an Arel condition (no SQL
  # built from strings: Brakeman reads that as a way in, 2026-12-14).
  def naming(rows, person, id_column, type_column)
    condition = rows[id_column].eq(person.id.to_i)
    type_column ? condition.and(rows[type_column].eq("Person")) : condition
  end
end
