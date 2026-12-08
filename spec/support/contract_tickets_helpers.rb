# frozen_string_literal: true

# A contract's Tickets step, answered the way the wizard leaves it
# (ContractTicketsAnswer), for specs about the steps that come after it:
# Financials and Review both send a draft with no answer back to Tickets.
module ContractTicketsHelpers
  # answer: "cocoscout", "elsewhere", "contractor", or "none". Merges into
  # the deal config already there, so call it after a spec sets the config.
  def answer_tickets(contract, answer = "none", tiers: [], url: nil, open_sales: true)
    tickets = ContractTicketsAnswer.new(answer: answer, url: url, tiers: tiers, discounts: [], open_sales: open_sales)
    contract.update!(draft_data: contract.draft_data.merge(
      "payment_config" => tickets.merge_into(contract.draft_payment_config), "ticketing" => tickets.ticketing
    ))
    contract
  end

  # Ticketing enabled for the organization: its box office is on. Only then
  # is "On CocoScout" an answer a contract can give.
  def enable_ticketing(organization)
    TicketingProfile.for(organization).update!(enabled: true)
    organization.reload
  end
end

RSpec.configure { |config| config.include ContractTicketsHelpers }
