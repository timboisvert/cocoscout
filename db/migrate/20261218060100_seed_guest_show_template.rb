# The notice to a contract's people that their show is part of a bigger one.
# Reads content_templates, a table from long before.
class SeedGuestShowTemplate < ActiveRecord::Migration[8.1]
  def up = GuestShowNotice.ensure!
  def down; end
end
