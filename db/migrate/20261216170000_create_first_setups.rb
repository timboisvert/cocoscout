# frozen_string_literal: true

# A person's first setup (FirstSetup): what they have answered, and the
# organization and show made from it, so they can leave and come back.
class CreateFirstSetups < ActiveRecord::Migration[8.1]
  def change
    create_table :first_setups do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: { unique: true }
      t.references :organization, foreign_key: { on_delete: :nullify }
      t.references :location, foreign_key: { on_delete: :nullify }
      t.references :production, foreign_key: { on_delete: :nullify }
      t.string :kind
      t.jsonb :answers, null: false, default: {}
      # They pressed "Put it on sale" and went to pay: Pro starting puts it on sale.
      t.datetime :sale_requested_at
      t.datetime :finished_at
      t.timestamps
    end
  end
end
