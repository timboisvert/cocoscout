# frozen_string_literal: true

# Today's pools take the new shape, with the same people in the same
# productions (TalentPoolConversion). Nothing is deleted: a list no
# production was casting from is set aside, as it was.
class MovesTodaysTalentPools < ActiveRecord::Migration[8.1]
  def up
    [ TalentPool, TalentPoolShare, TalentPoolMembership, TalentPoolProduction ].each(&:reset_column_information)
    TalentPoolConversion.call
  end

  def down; end
end
