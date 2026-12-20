# frozen_string_literal: true

# The notices a person gets about a sign-up say "spot", as every sign-up
# page does (1.5.3: never a slot). The words are changed where they stand,
# so a template someone edited keeps its edits. The {{slot_name}} variable
# keeps its name. Runs no app code.
class SignUpNoticesSaySpot < ActiveRecord::Migration[8.1]
  KEYS = %w[sign_up_confirmation sign_up_slot_changed sign_up_cancelled sign_up_slot_assigned sign_up_queued].freeze

  def up
    swap("Slot", "Spot", "slot", "spot")
    swap("Your registration", "Your spot", "your registration", "your spot")
  end

  def down
    swap("Your spot", "Your registration", "your spot", "your registration")
    swap("Spot", "Slot", "spot", "slot")
  end

  private

  def swap(from_upper, to_upper, from_lower, to_lower)
    keys = KEYS.map { |key| connection.quote(key) }.join(", ")
    %w[subject body message_body push_body].each do |column|
      execute <<~SQL
        UPDATE content_templates
        SET #{column} = replace(replace(replace(#{column}, '#{from_upper}', '#{to_upper}'), '#{from_lower}', '#{to_lower}'), '{{spot_name}}', '{{slot_name}}')
        WHERE key IN (#{keys}) AND #{column} IS NOT NULL
      SQL
    end
  end
end
