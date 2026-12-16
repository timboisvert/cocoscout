# frozen_string_literal: true

# Groups (a band or troupe with a profile of its own) are removed: nobody
# used them (Tim, 2026-12-14: "Is it actually being used by anyone? If it's
# not, we want to get rid of it"; then "Yes, remove it all"). Production
# held 2 groups of one member each, and no row anywhere named a group.
#
# This empties the four tables and leaves the tables themselves, which a
# later release drops (Tim, 2026-12-16: "Yes, keep them"). Migrations run
# while the servers still have the release before this one, and that code
# looks for a person's groups on every My page: with no table each of those
# pages fails, and so would going back to it. With an empty table it finds
# no groups. The rows go now because a membership left behind would stop its
# person from being merged or deleted.
#
# Before it removes anything it reads every column in the database whose name
# ends in "_type" and stops, changing nothing, if a row in any of them names
# a group (a role cast to one, a talent pool membership, an audition request,
# a headshot, a file): those rows would be left pointing at nothing. It reads
# the columns from the database itself, so a table added later is covered,
# and it runs no app code. The two email templates that were only for groups
# go with them.
class GroupsAreGone < ActiveRecord::Migration[8.1]
  # In this order: the first three name a group.
  TABLES = %w[group_invitations group_memberships groups_organizations groups].freeze

  def up
    named = rows_naming_a_group
    if named.any?
      raise ActiveRecord::MigrationError, <<~MESSAGE
        Groups were not removed: these rows still name a group.
        #{named.map { |column, count| "  #{column}: #{count}" }.join("\n")}
        Move or remove them first, then run this again.
      MESSAGE
    end

    TABLES.each { |table| execute "DELETE FROM #{connection.quote_table_name(table)}" if table_exists?(table) }
    execute "DELETE FROM content_templates WHERE key IN ('group_invitation', 'group_member_added')"
  end

  # What the tables held is not kept.
  def down; end

  private

  # { "table.column" => rows } for every "_type" column holding "Group".
  def rows_naming_a_group
    connection.tables.sort.each_with_object({}) do |table, named|
      connection.columns(table).each do |column|
        next unless column.name.end_with?("_type") && %i[string text].include?(column.type)

        count = connection.select_value("SELECT COUNT(*) FROM #{connection.quote_table_name(table)} WHERE #{connection.quote_column_name(column.name)} = 'Group'").to_i
        named["#{table}.#{column.name}"] = count if count.positive?
      end
    end
  end
end
