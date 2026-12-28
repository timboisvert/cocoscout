# frozen_string_literal: true

# Benefit tickets (1.6, Nonprofits): a nonprofit's box office can allow a
# fixed-price ticket type to say that part of its price is a donation. Off
# for every organization. The ticket type holds the value of what each
# buyer receives; each ticket keeps the value it was sold with, so a
# receipt and a year-end letter never change after the sale.
class BenefitTickets < ActiveRecord::Migration[8.1]
  def change
    add_column :ticketing_profiles, :benefit_tickets_enabled, :boolean, null: false, default: false
    add_column :ticket_tiers, :benefit_value_cents, :integer
    add_column :tickets, :benefit_value_cents, :integer
  end
end
