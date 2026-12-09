# frozen_string_literal: true

# A course's prices, a run's own (Tim, 2026-12-09: the pieces folded into
# 1.5). A course (a production of type "course") gets its own settings row:
# its regular price, its spots, and who pays the fees when that differs from
# Courses settings. A run uses the course's unless it has its own.
#
# A price can also change by period: any number of named periods, each with
# a price, a first day, and a last day (a date, or a number of days before
# the first session). The early bird price becomes one period named "Early
# bird". A registration remembers the name of the price it was held at.
#
# The course takes its latest run's price and spots; a run that differs keeps
# its own. Reads and writes with SQL only, so no app code runs here.
class CoursePricesByPeriod < ActiveRecord::Migration[8.1]
  def up
    create_table :course_setups do |t|
      t.references :production, null: false, foreign_key: true, index: { unique: true }
      t.integer :price_cents
      t.integer :capacity
      t.string :fee_mode
      t.timestamps
    end

    create_table :course_price_periods do |t|
      # The course's period (production), or one run's own (course_offering).
      t.references :production, foreign_key: true
      t.references :course_offering, foreign_key: true
      t.string :name
      t.integer :price_cents, null: false
      t.date :starts_on
      t.date :ends_on
      t.integer :ends_days_before
      t.timestamps
    end

    add_column :course_offerings, :own_prices, :boolean, default: false, null: false
    add_column :course_offerings, :own_capacity, :boolean, default: false, null: false
    add_column :course_registrations, :price_name, :string

    carry_prices_over
  end

  def down
    remove_column :course_registrations, :price_name
    remove_column :course_offerings, :own_capacity
    remove_column :course_offerings, :own_prices
    drop_table :course_price_periods
    drop_table :course_setups
  end

  private

  def carry_prices_over
    courses = select_all(<<~SQL.squish).to_a
      SELECT productions.id, organizations.time_zone FROM productions
      JOIN organizations ON organizations.id = productions.organization_id
      WHERE productions.production_type = 'course'
    SQL
    courses.each do |course|
      zone = ActiveSupport::TimeZone[course["time_zone"].to_s] || ActiveSupport::TimeZone["UTC"]
      runs = select_all(<<~SQL.squish).to_a
        SELECT id, price_cents, capacity, early_bird_price_cents, early_bird_deadline FROM course_offerings
        WHERE production_id = #{course['id'].to_i} ORDER BY created_at DESC, id DESC
      SQL
      next if runs.empty?

      latest = runs.first
      execute(<<~SQL.squish)
        INSERT INTO course_setups (production_id, price_cents, capacity, created_at, updated_at)
        VALUES (#{course['id'].to_i}, #{latest['price_cents'].to_i}, #{latest['capacity'] ? latest['capacity'].to_i : 'NULL'}, NOW(), NOW())
      SQL
      insert_early_bird("production_id", course["id"], early_bird(latest, zone))

      runs.drop(1).each do |run|
        own_prices = run["price_cents"].to_i != latest["price_cents"].to_i || early_bird(run, zone) != early_bird(latest, zone)
        own_capacity = run["capacity"]&.to_i != latest["capacity"]&.to_i
        next unless own_prices || own_capacity

        execute("UPDATE course_offerings SET own_prices = #{own_prices}, own_capacity = #{own_capacity} WHERE id = #{run['id'].to_i}")
        insert_early_bird("course_offering_id", run["id"], early_bird(run, zone)) if own_prices
      end
    end
  end

  # [price_cents, last day] of a run's early bird price, in the
  # organization's time zone: the day its deadline fell on (a deadline at
  # midnight ended the day before).
  def early_bird(run, zone)
    return nil if run["early_bird_price_cents"].nil? || run["early_bird_deadline"].nil?

    deadline = run["early_bird_deadline"]
    deadline = ActiveSupport::TimeZone["UTC"].parse(deadline.to_s) unless deadline.respond_to?(:in_time_zone) && !deadline.is_a?(String)
    [ run["early_bird_price_cents"].to_i, (deadline - 1.second).in_time_zone(zone).to_date ]
  end

  def insert_early_bird(owner_column, owner_id, early)
    return if early.nil?

    execute(<<~SQL.squish)
      INSERT INTO course_price_periods (#{owner_column}, name, price_cents, ends_on, created_at, updated_at)
      VALUES (#{owner_id.to_i}, 'Early bird', #{early[0]}, '#{early[1].iso8601}', NOW(), NOW())
    SQL
  end
end
