# frozen_string_literal: true

# A production's tagline: the one line that goes under its name ("A Holiday
# Sketch Show"). An organization's own website reads it, with the description
# and poster, to show the production the way CocoScout has it (Tim,
# 2026-11-30: a producer changes the "description or a new tagline or a new
# image ... and have it automatically then be reflected in the website").
class AddTaglineToProductions < ActiveRecord::Migration[8.1]
  def change
    add_column :productions, :tagline, :string
  end
end
