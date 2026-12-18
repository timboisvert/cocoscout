# frozen_string_literal: true

# The casting board (1.5.2): the answers worth reading while casting, and what
# an organization's team notes about a person.
class CreateCastingNotesAndShownQuestions < ActiveRecord::Migration[8.1]
  def change
    add_column :questions, :show_when_casting, :boolean, null: false, default: false

    create_table :casting_notes do |t|
      t.references :organization, null: false, foreign_key: true, index: false
      t.references :person, null: false, foreign_key: true
      t.references :updated_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.text :body, null: false
      t.timestamps
      t.index %i[organization_id person_id], unique: true
    end
  end
end
