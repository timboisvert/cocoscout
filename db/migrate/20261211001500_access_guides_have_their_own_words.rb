# frozen_string_literal: true

# An access guide's own words (Tim, 2026-12-10: "we might not want it to say
# 'Getting to the Rouge Room'"): its heading, and words of the organization's
# own before and after the list. On a location they are for every room there;
# a room's own replace them for that room. Columns only, so no app code runs.
class AccessGuidesHaveTheirOwnWords < ActiveRecord::Migration[8.1]
  def change
    %i[locations location_spaces].each do |table|
      add_column table, :access_guide_title, :string
      add_column table, :access_guide_intro, :text
      add_column table, :access_guide_closing, :text
    end
  end
end
