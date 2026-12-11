# frozen_string_literal: true

module Ticketing
  # Brings a chart drawn before the designer into its shape, moving
  # nothing: each table top the layout computes becomes a SeatTable row
  # where it is drawn today. Safe to run again (a table that has a row
  # keeps it).
  class ChartCarryOver
    def self.run!
      SeatSection.where(kind: "tables").includes(:seats, :tables).find_each { |section| new(section).tables! }
    end

    def initialize(section)
      @section = section
    end

    def tables!
      have = @section.tables.index_by(&:label)
      @section.computed_table_tops.each do |top|
        next if have.key?(top[:label])

        @section.tables.create!(label: top[:label], x: top[:cx], y: top[:cy], width: top[:width], height: top[:height],
                                shape: top[:shape], sides: @section.seat_sides.join(" "))
      end
    end
  end
end
