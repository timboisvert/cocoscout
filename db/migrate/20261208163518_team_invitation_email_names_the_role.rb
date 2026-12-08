# frozen_string_literal: true

# The invitation to an organization's team names what the person is invited
# to do: "You're invited as Box office and Marketing." (OrganizationAccess;
# Tim, 2026-12-08). The line goes in after the opening one, only in a
# template that still has that opening line as it was seeded and doesn't
# name the role yet; a template whose text someone changed is left alone.
class TeamInvitationEmailNamesTheRole < ActiveRecord::Migration[8.1]
  OPENING = "<p>You've been invited to join <strong>{{organization_name}}</strong>'s team on CocoScout.</p>"
  ROLE_LINE = "{{#role_names}}\n<p>You're invited as {{role_names}}.</p>\n{{/role_names}}"

  def up
    template = ContentTemplate.find_by(key: "team_organization_invitation")
    return if template.nil? || template.body.to_s.include?("role_names") || !template.body.to_s.include?(OPENING)

    variables = Array(template.available_variables)
    variables += [ { "name" => "role_names", "description" => "What they're invited as: Manager, or their roles (Box office and Marketing)" } ]
    template.update!(body: template.body.sub(OPENING) { "#{OPENING}\n#{ROLE_LINE}" }, available_variables: variables)
  end

  def down
    template = ContentTemplate.find_by(key: "team_organization_invitation")
    return if template.nil?

    variables = Array(template.available_variables).reject { |v| v["name"] == "role_names" }
    template.update!(body: template.body.to_s.sub("\n#{ROLE_LINE}", ""), available_variables: variables)
  end
end
