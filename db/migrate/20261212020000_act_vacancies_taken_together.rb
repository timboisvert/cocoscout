# frozen_string_literal: true

# When a performer gives up several acts in a show, the production team
# chooses whether different people may take different acts (the default) or
# one person takes all of them, and the invitations follow that choice (Tim,
# 2026-12-12). The choice is kept on each of the acts' vacancies. The words
# of the invitations for several acts, and of the notice when someone claims
# several, are seeded templates (VacancyTemplates); content_templates is the
# only table that reads.
class ActVacanciesTakenTogether < ActiveRecord::Migration[8.1]
  def up
    add_column :role_vacancies, :taken_together, :boolean, default: false, null: false
    VacancyTemplates.ensure!
  end

  def down
    ContentTemplate.where(key: [ VacancyTemplates::INVITE_SEVERAL, VacancyTemplates::INVITE_TOGETHER, VacancyTemplates::FILLED_SEVERAL ]).delete_all
    remove_column :role_vacancies, :taken_together
  end
end
