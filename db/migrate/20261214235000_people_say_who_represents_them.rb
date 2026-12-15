# frozen_string_literal: true

# Profile refresh: who a performer is represented by (an agency, an agent,
# a manager), in their own words, beside their union on their public
# profile (Tim, 2026-12-14: "if you're doing union status, you should also
# do representation"). Optional, and nothing is filled in for anyone.
class PeopleSayWhoRepresentsThem < ActiveRecord::Migration[8.1]
  def change
    add_column :people, :representation, :string, limit: 120
  end
end
