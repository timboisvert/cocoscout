# A request for availability: which dates, which people, and by when. The
# answers stay where they always were (show_availabilities); this records
# that the production team requested them. Seeds its two templates, which
# reads content_templates, a table from long before.
class AvailabilityRequests < ActiveRecord::Migration[8.1]
  def up
    create_table :availability_requests do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :production, null: false, foreign_key: true
      t.references :requested_by, foreign_key: { to_table: :users }
      t.date :reply_by, null: false
      t.text :note
      t.jsonb :show_ids, null: false, default: []
      t.jsonb :person_ids, null: false, default: []
      t.datetime :reminded_at
      t.timestamps
    end
    AvailabilityRequestTemplates.ensure!
  end

  def down
    drop_table :availability_requests
  end
end
