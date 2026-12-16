# frozen_string_literal: true

# One performer who says they are in a show (OutsideShow). hidden: they keep
# it off their public profile, with the switch on its row in My Profile.
class OutsideShowPerson < ApplicationRecord
  belongs_to :outside_show
  belongs_to :person
end
