# frozen_string_literal: true

# A replacement can be a different kind of act from the one that dropped out:
# the vacancy records what can take its spot, and the invitation says so.
class WhatCanTakeAVacantSpot < ActiveRecord::Migration[8.1]
  def up
    # Nothing until someone chooses: a vacancy from before this is filled as it always was
    add_column :role_vacancies, :take_rule, :string
    add_column :role_vacancies, :take_label_ids, :bigint, array: true, null: false, default: []
    VacancyTemplates.ensure!(keys: [ VacancyTemplates::INVITE_ANY, VacancyTemplates::INVITE_KIND ])
  end

  def down
    remove_column :role_vacancies, :take_label_ids
    remove_column :role_vacancies, :take_rule
  end
end
