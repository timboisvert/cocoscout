# frozen_string_literal: true

# The Contact button on a public profile is on for everyone, and anyone can
# switch theirs off (Tim, 2026-12-15: "Yes, for everyone"). It has a column of
# its own, on from the start: hide_contact_info meant showing the person's
# email address and phone number, and the code running until this release has
# taken over still reads it that way. Nothing reads it from here on.
class ContactButtonIsOnForEveryone < ActiveRecord::Migration[8.1]
  def change
    add_column :people, :contact_button, :boolean, default: true, null: false
  end
end
