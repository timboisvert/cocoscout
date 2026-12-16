# frozen_string_literal: true

# The Profile refresh (1.5.1). Under a performer's name their page says what
# they do and where ("Comic and host · Chicago"), and it lists the dates they
# are cast in, which one switch turns off.
class PeopleHaveAHeadlineACityAndComingDates < ActiveRecord::Migration[8.1]
  def change
    add_column :people, :headline, :string, limit: 80
    add_column :people, :city, :string, limit: 80
    add_column :people, :coming_dates_visible, :boolean, default: true, null: false
  end
end
