# frozen_string_literal: true

# Groups (a band or troupe with a profile of its own) are removed: nobody
# used them (Tim, 2026-12-14: "Is it actually being used by anyone? If it's
# not, we want to get rid of it"; then "Yes, remove it all"). Production
# held 2 groups of one member each, and no row anywhere named a group.
#
# This drops the groups, their memberships, their invitations, and the
# table that tied a group to an organization. Before it drops anything it
# reads every column in the database whose name ends in "_type" and stops,
# changing nothing, if a row in any of them names a group (a role cast to
# one, a talent pool membership, an audition request, a headshot, a file):
# dropping the groups then would leave those rows pointing at nothing. It
# reads the columns from the database itself, so a table added later is
# covered, and it runs no app code. The two email templates that were only
# for groups go with them.
class GroupsAreGone < ActiveRecord::Migration[8.1]
  TABLES = %w[group_invitations group_memberships groups_organizations groups].freeze

  def up
    named = rows_naming_a_group
    if named.any?
      raise ActiveRecord::MigrationError, <<~MESSAGE
        Groups were not dropped: these rows still name a group.
        #{named.map { |column, count| "  #{column}: #{count}" }.join("\n")}
        Move or remove them first, then run this again.
      MESSAGE
    end

    TABLES.each { |table| drop_table table, if_exists: true }
    execute "DELETE FROM content_templates WHERE key IN ('group_invitation', 'group_member_added')"
  end

  # The tables come back empty: what they held is not kept.
  def down
    create_table "groups" do |t|
      t.string "name", null: false
      t.text "bio"
      t.string "email", null: false
      t.string "phone"
      t.string "website"
      t.string "public_key", null: false
      t.text "old_keys"
      t.datetime "archived_at"
      t.timestamps
      t.text "profile_visibility_settings", default: "{}"
      t.boolean "hide_contact_info", default: true, null: false
      t.boolean "headshots_visible", default: true, null: false
      t.boolean "resumes_visible", default: true, null: false
      t.boolean "social_media_visible", default: true, null: false
      t.datetime "public_key_changed_at"
      t.boolean "bio_visible", default: true, null: false
      t.boolean "videos_visible", default: true, null: false
      t.boolean "performance_credits_visible", default: true, null: false
      t.boolean "public_profile_enabled", default: true, null: false
      t.index [ "archived_at" ]
      t.index [ "created_at" ]
      t.index [ "name" ]
      t.index [ "public_key" ], unique: true
    end

    create_table "group_invitations" do |t|
      t.string "email", null: false
      t.bigint "group_id", null: false
      t.string "token", null: false
      t.integer "permission_level", default: 2, null: false
      t.datetime "accepted_at"
      t.integer "invited_by_person_id"
      t.string "name", null: false
      t.timestamps
      t.index [ "email" ]
      t.index [ "group_id" ]
      t.index [ "token" ], unique: true
    end
    add_foreign_key "group_invitations", "groups"

    create_table "group_memberships" do |t|
      t.bigint "group_id", null: false
      t.bigint "person_id", null: false
      t.integer "permission_level", default: 0, null: false
      t.text "notification_preferences"
      t.timestamps
      t.boolean "show_on_profile", default: true, null: false
      t.index [ "group_id", "person_id" ], unique: true
      t.index [ "group_id" ]
      t.index [ "person_id" ]
    end
    add_foreign_key "group_memberships", "groups"
    add_foreign_key "group_memberships", "people"

    create_table "groups_organizations", id: false do |t|
      t.integer "group_id", null: false
      t.integer "organization_id", null: false
      t.index [ "group_id", "organization_id" ], unique: true
      t.index [ "group_id" ]
      t.index [ "organization_id" ]
    end
  end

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
