# frozen_string_literal: true

require "rails_helper"

# Working the door on a tablet (Tim, 2026-12-09: "Work the door only"): from
# tablet width the page that works a show is two panes, the list on the
# left, and Scan or Sell with the counts and the last result on the right,
# with buttons 56 pixels tall. Layout classes do it; a phone keeps its one
# column, and the page's controller targets are as they were.
RSpec.describe "Working the door on a tablet", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory", owner: owner) }
  let(:production) { create(:production, organization: org) }
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: 2.hours.from_now)) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20) }

  before do
    TicketingProfile.for(org).update!(enabled: true)
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" })
    order.update!(buyer_name: "Dana Scully", buyer_email: "dana@example.com")
    TicketOrderSettlement.settle!(order)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def classes(node) = node["class"].to_s.split

  it "puts the list in one pane and the counts, the last result, Scan, and Sell in the other" do
    get door_path(listing)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)

    # The whole width from lg, for this page only.
    expect(classes(page.at_css("main"))).to include("max-w-2xl", "md:max-w-none")
    grid = page.at_css("[data-door-pane='work']").parent
    expect(classes(grid)).to include("md:grid", "md:grid-cols-2")
    expect(grid.element_children.map { |pane| pane["data-door-pane"] }).to eq(%w[work list])

    # The right pane, first in the page so a phone reads it in the old
    # order, and second on a tablet; it stays on screen as the list scrolls.
    work = page.at_css("[data-door-pane='work']")
    expect(classes(work)).to include("md:order-2", "md:sticky", "md:overflow-y-auto")
    inside = work.css("[data-door-target]").map { |node| node["data-door-target"] }
    expect(inside & %w[checkedIn sold comped available banner sellPanel scanPanel]).to eq(%w[checkedIn sold comped available banner sellPanel scanPanel])
    expect(work.css("[data-door-target='modeButton']").map { |button| button["data-mode"] }).to eq(%w[list scan sell])
    expect(work.at_css("[data-door-target='listPanel']")).to be_nil

    # The list is on screen from lg whichever of List, Scan, and Sell shows.
    list = page.at_css("[data-door-pane='list'] [data-door-target='listPanel']")
    expect(classes(page.at_css("[data-door-pane='list']"))).to include("md:order-1")
    expect(classes(list)).to include("md:!block")
    expect(classes(list)).not_to include("hidden")
    # Scan stays beside it unless Sell shows; the List button has nothing
    # to switch to, so it is hidden from lg, on a plain wrapper.
    scan = page.at_css("[data-door-target='scanPanel']")
    expect(classes(scan)).to include("hidden", "md:!block", "md:peer-[:not(.hidden)]/sell:!hidden")
    expect(classes(page.at_css("[data-door-target='sellPanel']"))).to include("hidden", "peer/sell")
    expect(classes(page.at_css("[data-door-target='sellPanel']"))).not_to include("md:!block")
    list_button = page.at_css("[data-door-target='modeButton'][data-mode='list']")
    expect(classes(list_button.parent)).to eq(%w[md:hidden])
    expect(classes(list_button)).not_to include("md:hidden")
    expect(classes(list_button.parent.parent)).to include("grid-cols-3", "md:grid-cols-2")

    # Each target is there once, as before, and buttons are 56 pixels from lg.
    %w[listPanel scanPanel sellPanel banner results filterInput codeInput here viewport video startButton stopButton lastScans partySheet].each do |target|
      expect(page.css("[data-door-target='#{target}']").size).to eq(1), "expected one #{target}"
    end
    %w[scan sell].each { |mode| expect(classes(page.at_css("[data-door-target='modeButton'][data-mode='#{mode}']"))).to include("md:min-h-14") }
    expect(classes(page.at_css("[data-door-sell-target='cashButton']"))).to include("md:min-h-14")
    expect(classes(page.at_css("[data-door-sell-target='plus']"))).to include("w-11", "h-11", "md:w-14", "md:h-14")
    expect(classes(page.at_css("[data-door-target='party'] button"))).to include("h-11", "md:h-14")
    expect(classes(page.at_css("#door-filter"))).to include("md:min-h-14")
  end

  it "shows the sale beside the list before the door opens, with no Scan and no buttons to choose from" do
    later = create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: 3.days.from_now.change(hour: 19)))
    later.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20)
    get door_path(later)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(response.body).to include("Check-in starts")
    expect(classes(page.at_css("[data-door-target='sellPanel']"))).to include("hidden", "md:!block")
    expect(classes(page.at_css("[data-door-target='scanPanel']"))).to include("hidden")
    expect(classes(page.at_css("[data-door-target='scanPanel']"))).not_to include("md:!block")
    tablist = page.at_css("[role='tablist'][aria-label='How to check people in']")
    expect(tablist.css("[data-door-target='modeButton']").map { |button| button["data-mode"] }).to eq(%w[list sell])
    expect(classes(tablist.parent)).to eq(%w[md:hidden])
  end

  it "keeps the other pages of working the door in their one column" do
    get door_index_path
    expect(response).to have_http_status(:ok)
    expect(classes(Nokogiri::HTML(response.body).at_css("main"))).to include("max-w-2xl")
    expect(response.body).not_to include("md:max-w-none")
  end
end
