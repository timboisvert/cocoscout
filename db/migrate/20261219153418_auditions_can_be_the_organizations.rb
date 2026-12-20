# frozen_string_literal: true

# An audition can be the whole organization's, with no production (Tim,
# 2026-12-19): its decisions fill talent pools or cast in any show. Every
# audition now names its organization; a production's audition names its
# production's. Runs no app code.
class AuditionsCanBeTheOrganizations < ActiveRecord::Migration[8.1]
  def up
    add_reference :audition_cycles, :organization, foreign_key: true
    execute <<~SQL
      UPDATE audition_cycles c SET organization_id = p.organization_id
      FROM productions p WHERE p.id = c.production_id
    SQL
    change_column_null :audition_cycles, :organization_id, false
    change_column_null :audition_cycles, :production_id, true
  end

  def down
    change_column_null :audition_cycles, :production_id, false
    remove_reference :audition_cycles, :organization
  end
end
