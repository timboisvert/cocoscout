# frozen_string_literal: true

# The emails and the team's notification about paying for a course over
# time (1.7, CoursePaymentPlans). Reads content_templates, a table from
# long before; ensure! adds only the templates that are missing.
class SeedCoursePaymentTemplates < ActiveRecord::Migration[8.1]
  def up
    CourseTemplates.ensure!(keys: CourseTemplates::PAYMENT_PLAN_KEYS)
  end

  def down; end
end
