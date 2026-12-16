# frozen_string_literal: true

# One date a performer is cast in and keeps off their public profile, chosen
# in My Profile's Upcoming shows. It is kept by person and date, not on the
# casting: someone taken off a date and cast in it again has it still hidden.
class ProfileHiddenDate < ApplicationRecord
  belongs_to :person
  belongs_to :show
end
