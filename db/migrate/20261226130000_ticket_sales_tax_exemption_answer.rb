# frozen_string_literal: true

# Sales tax on a nonprofit's tickets, as one answer for the whole box
# office (1.6): tax is collected ("none"), every ticket sale is exempt
# ("all"), or some productions and dates are ("some"). The exemption
# itself is a tax rule, as it always was; this is which question the
# organization answered. And the day a certificate's ending was last
# reminded about, so a reminder goes once.
class TicketSalesTaxExemptionAnswer < ActiveRecord::Migration[8.1]
  def change
    add_column :ticketing_profiles, :ticket_tax_exemptions, :string, null: false, default: "none"
    add_column :nonprofit_profiles, :exemption_reminded_for, :date
  end
end
