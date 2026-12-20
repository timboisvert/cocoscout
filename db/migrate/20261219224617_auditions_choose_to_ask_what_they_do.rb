# frozen_string_literal: true

# "What do you do?" is a built-in question on an audition's Form, asked
# unless the team turns it off (Tim, 2026-12-19).
class AuditionsChooseToAskWhatTheyDo < ActiveRecord::Migration[8.1]
  def change
    add_column :audition_cycles, :ask_what_they_do, :boolean, default: true, null: false
  end
end
