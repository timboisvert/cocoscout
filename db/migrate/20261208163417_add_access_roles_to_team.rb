# frozen_string_literal: true

# A person on an organization's team can hold several roles at once (Box
# office and Marketing), and an invitation to the team carries the roles the
# person is invited with (OrganizationAccess; Tim, 2026-12-08: "Just build
# it all"). The grid a person's roles give stays in module_grants, as
# before. organization_roles.access_template named the one role a person
# could hold; its value moves into access_roles and the column is left for
# a later migration to drop (the model ignores it).
class AddAccessRolesToTeam < ActiveRecord::Migration[8.1]
  ROLES = %w[bookkeeper accountant box_office show_scheduler education_manager marketing].freeze

  def up
    add_column :organization_roles, :access_roles, :jsonb, default: [], null: false
    add_column :team_invitations, :access_roles, :jsonb, default: [], null: false

    execute <<~SQL.squish
      UPDATE organization_roles
         SET access_roles = jsonb_build_array(access_template)
       WHERE access_template IN (#{ROLES.map { |role| connection.quote(role) }.join(', ')})
    SQL
  end

  def down
    remove_column :team_invitations, :access_roles
    remove_column :organization_roles, :access_roles
  end
end
