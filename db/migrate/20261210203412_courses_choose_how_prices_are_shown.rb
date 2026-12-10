# frozen_string_literal: true

# Courses show a price the way tickets do: all in, or before taxes and fees
# with what is added named beside it (Tim, 2026-12-10: "It should show the
# base price and say plus tax and fees ... Like we do with tickets ... maybe
# I should be able to configure this"). All in until an organization chooses,
# as course prices were shown before.
class CoursesChooseHowPricesAreShown < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :course_price_display, :string, null: false, default: "all_in"
  end
end
