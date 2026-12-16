# frozen_string_literal: true

# The reminder a nonprofit gets before its months with no monthly fee end.
class SeedNonprofitCompEndingTemplate < ActiveRecord::Migration[8.1]
  def up = PlatformTemplates.ensure!(keys: %w[nonprofit_comp_ending])
  def down = ContentTemplate.where(key: "nonprofit_comp_ending").delete_all
end
