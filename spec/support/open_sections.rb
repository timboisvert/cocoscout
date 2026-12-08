# frozen_string_literal: true

# A section's own page on the Producer plan (Manage::PaidFeatureGate,
# manage/open_sections/nothing_yet): the section opens, says what it is, and
# says what Pro adds. It replaced the 402 paywall (Tim, 2026-11-30).
RSpec::Matchers.define :be_an_open_section_page do |feature = nil|
  match do |response|
    marker = feature ? %(data-open-section="#{feature}") : "data-open-section="
    response.status == 200 && response.body.include?(marker) && response.body.include?("data-pro-callout=")
  end

  failure_message do |response|
    "expected the section's own page#{" for #{feature}" if feature} (200, with its Pro callout), got #{response.status}"
  end
end

# A contract that goes live lands in an organization made for a contractor
# who runs none (ContractLanding). Specs about what is true before a
# contract has landed anywhere (the My pages, choosing an organization)
# switch that off with `landing: false`, so their contractor is someone
# whose contract is still unconnected.
RSpec.configure do |config|
  config.before(:each, landing: false) do
    allow(ContractLanding).to receive_messages(arrive!: nil, place!: nil)
  end
end
