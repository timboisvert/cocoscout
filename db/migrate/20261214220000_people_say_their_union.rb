# frozen_string_literal: true

# Profile refresh, piece 4: a performer's union, in their own words
# ("Non-union", "SAG-AFTRA"), under their name on their page and on their
# profile card. Optional, and nothing is filled in for anyone.
class PeopleSayTheirUnion < ActiveRecord::Migration[8.1]
  def change
    add_column :people, :union_status, :string, limit: 60
  end
end
