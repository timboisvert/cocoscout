# frozen_string_literal: true

# A season (Tim, 2026-12-09, the redrawn season page): a subscription is a
# grid of productions by series ("Opening Friday", "Saturday night"), priced
# by zone, and sold as a series (the same night and the same seats at every
# show), as "They choose" (a date and seats picked for each production), or
# both. A subscriber may request other seats while renewal is open.
class SeasonsHaveSeriesAndZonePrices < ActiveRecord::Migration[8.0]
  def change
    create_table :ticket_pass_series do |t|
      t.references :ticket_pass, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.integer :position, null: false, default: 0
      t.timestamps
    end

    add_reference :ticket_pass_shows, :ticket_pass_series, foreign_key: { on_delete: :cascade }
    add_column :ticket_passes, :zone_prices, :jsonb, null: false, default: {}
    add_column :ticket_passes, :subscriber_dates, :string, null: false, default: "series"

    add_reference :ticket_subscriptions, :ticket_pass_series, foreign_key: { on_delete: :nullify }
    add_reference :ticket_subscriptions, :renewal_series, foreign_key: { to_table: :ticket_pass_series, on_delete: :nullify }
    add_reference :ticket_subscriptions, :ticket_pass_holding, foreign_key: { on_delete: :nullify }
    add_column :ticket_subscriptions, :zone_name, :string
    add_column :ticket_subscriptions, :seat_request, :text
    add_column :ticket_subscriptions, :seat_requested_at, :datetime
    add_column :ticket_subscriptions, :seat_request_answered_at, :datetime

    # The new emails, and the renewal email no longer says to reply for
    # other seats (they are requested on the subscriber's page).
    reversible do |dir|
      dir.up do
        TicketingTemplates.ensure!(keys: %w[ticket_subscription_welcome_choose ticket_subscription_renewal_choose ticket_subscription_seats_changed ticket_subscription_seat_request])
        TicketingTemplates.ensure!(keys: %w[ticket_subscription_renewal], overwrite: true)
      end
    end
  end
end
