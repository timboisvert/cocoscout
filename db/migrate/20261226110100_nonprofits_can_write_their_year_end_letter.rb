# frozen_string_literal: true

# The opening words of a nonprofit's year-end letter to its donors, when it
# writes its own. The list of donations, the tax sentence, and the
# signature are always there, so the letter never loses what a donor needs.
class NonprofitsCanWriteTheirYearEndLetter < ActiveRecord::Migration[8.1]
  def change
    add_column :nonprofit_profiles, :letter_message, :text
  end
end
