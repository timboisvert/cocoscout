# frozen_string_literal: true

# A visitor to a performer's page can make a page of their own from it
# ("Make yours"). The person made that way remembers whose page it was, so we
# can see which pages bring new performers. Empty for everyone already here.
class PeopleRememberWhosePageBroughtThem < ActiveRecord::Migration[8.1]
  def change
    add_column :people, :signed_up_from_person_id, :bigint
    add_index :people, :signed_up_from_person_id
  end
end
