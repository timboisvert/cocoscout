# frozen_string_literal: true

# An audition has a name of its own (Tim, 2026-12-19): "Stars & Garters
# company" for the organization's, "Comic-Tease! auditions" when nobody names
# a production's. Today's auditions keep no name and are called by their
# production's. Runs no app code.
class AuditionsHaveNames < ActiveRecord::Migration[8.1]
  def change
    add_column :audition_cycles, :name, :string
  end
end
