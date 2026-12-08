# frozen_string_literal: true

# The Pro sections an organization has said it wants to use (OpenSections):
# a section shows by use, not by plan (Tim, 2026-12-04). Pressing "Start
# using Staffing" adds "staffing" here; an organization that already has
# its own things in a section is added the first time anyone looks.
class AddStartedSectionsToOrganizations < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :started_sections, :string, array: true, default: [], null: false
  end
end
