# frozen_string_literal: true

# A course has seats, not spots (Tim, 2026-12-10: "We should call these
# seats and not spots"). The course templates already stored (the refund
# email in production, the waitlist and approval ones in a database that
# ran the earlier 1.5 migrations) are reworded in place, word by word, so
# any other edit made to them is kept. A {{variable}} such as
# {{spots_remaining}} is not a word by itself and is left alone.
class CourseTemplatesSaySeats < ActiveRecord::Migration[8.1]
  class Template < ActiveRecord::Base
    self.table_name = "content_templates"
  end

  COLUMNS = %w[name subject body message_body push_body].freeze
  WORDS = { "Spots" => "Seats", "spots" => "seats", "Spot" => "Seat", "spot" => "seat" }.freeze

  def up
    Template.where("key LIKE 'course%'").find_each do |template|
      changes = COLUMNS.filter_map do |column|
        before = template[column]
        next if before.blank?

        after = before.gsub(/\b(?<!on the )(Spots|spots|Spot|spot)\b/) { WORDS.fetch(Regexp.last_match(1)) }
        [ column, after ] if after != before
      end.to_h
      template.update_columns(changes.merge("updated_at" => Time.current)) if changes.any?
    end
  end

  def down
    # The words stay: nothing is lost by them.
  end
end
