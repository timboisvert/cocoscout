# frozen_string_literal: true

require "rails_helper"

# Year-end letters (1.6, Nonprofits): one letter to each donor for the
# calendar year, listing each donation with its date and amount, with the
# tax sentence when the organization's receipts carry one.
RSpec.describe "Year-end letters to donors", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, owner: owner, books_categories_set_up_at: Time.current) }
  # Last year: every day of it is behind us, whatever today is. (With the
  # current year, a donation dated March 14 is in the future each January.)
  let(:year) { Date.current.year - 1 }

  def sign_in
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def record!(how, dollars, name: nil, email: nil, on: Date.new(year, 3, 14), **rest)
    Ticketing::Donations.record!(organization: org, how: how, by: owner, amount_cents: dollars * 100, donor_name: name, donor_email: email,
                                 received_on: on, thank_you: false, **rest)
  end

  before do
    TicketingProfile.for(org).update!(enabled: true, donations_enabled: true)
    org.nonprofit_status.answer!(true, by: owner, details: { kind: "c3", signer_name: "Marguerite Abara", signer_title: "Managing Director" },
                                       payer: { legal_name: "Riverside Players, Inc.", ein: "364471902" })
    rig = org.donation_campaigns.create!(name: "New lighting rig")
    record!("check", 100, name: "Devon Whitlock", email: "devon@example.com")
    record!("cash", 250, name: "Devon Whitlock", email: "devon@example.com", on: Date.new(year, 6, 19), purpose: rig)
    record!("in_kind", 0, name: "Devon Whitlock", email: "devon@example.com", on: Date.new(year, 6, 20), description: "Twelve stage lights")
    record!("check", 240, name: "Tomasz Reyes")
    record!("grant", 7_500, name: "State Arts Council", email: "grants@example.org")
    record!("cash", 20)
    record!("check", 900, name: "Last Year", email: "last@example.com", on: Date.new(year - 1, 12, 30))
  end

  it "groups a year's donations by donor, with what each one's letter lists" do
    donor_year = DonorYear.new(org, year)
    expect(donor_year.donors.map(&:display_name)).to eq([ "State Arts Council", "Devon Whitlock", "Tomasz Reyes" ])
    devon = donor_year.find("devon@example.com")
    expect(devon.lines.map(&:label)).to eq([ "March 14 · General", "June 19 · New lighting rig", "June 20 · Twelve stage lights, goods or services" ])
    expect(devon.total_cents).to eq(35_000)
    expect(devon.what_words).to eq("3 donations, one by check")
    expect(donor_year.find("name:tomasz reyes").what_words).to eq("1 donation, by check · no email")
    expect(donor_year.find("grants@example.org").what_words).to eq("1 grant: no letter")
    expect(donor_year.to_send.map(&:key)).to eq([ "devon@example.com" ])
    expect(donor_year.to_print.map(&:key)).to eq([ "name:tomasz reyes" ])
    expect(donor_year.total_cents).to eq(811_000)
    expect(DonorYear.years(org)).to eq([ year, year - 1 ])
  end

  it "shows who gets one and the letter as the donor will read it" do
    sign_in
    get manage_donation_letters_path(year: year, donor: "devon@example.com")
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-letter-totals]").text.squish).to include("Donors in #{year} 3", "Donated $8,110.00", "With no email: to print 1")
    expect(page.css("[data-letter-donor]").map { |row| row["data-letter-donor"] }).to eq([ "grants@example.org", "devon@example.com", "name:tomasz reyes" ])
    letter = page.at_css("[data-letter-preview]").text.squish
    expect(letter).to include("Riverside Players, Inc.", "Dear Devon,", "Thank you for supporting #{org.name} in #{year}.",
                              "March 14 · General $100.00", "June 19 · New lighting rig $250.00", "No value stated", "Total", "$350.00",
                              "Riverside Players, Inc. is a 501(c)(3) organization, EIN 36-4471902. Except where shown, no goods or services were provided in exchange for these donations.",
                              "With thanks,", "Marguerite Abara, Managing Director")
    expect(page.text).to include("Send 1 letter", "Print the 1 with no email", "Send me a test", "Change the letter's text")
  end

  it "sends each letter once, with its PDF, and one donor's again when asked" do
    sign_in
    perform_enqueued_jobs { post manage_send_donation_letters_path(year: year) }
    expect(flash[:notice]).to eq("1 letter for #{year} is on its way.")
    letter = org.donation_letters.sole
    expect(letter).to have_attributes(year: year, donor_key: "devon@example.com", total_cents: 35_000, donations_count: 3)
    mail = ActionMailer::Base.deliveries.last
    expect(mail.to).to eq([ "devon@example.com" ])
    expect(mail.subject).to eq("Your #{year} donations to #{org.name}")
    expect(mail.attachments.map(&:content_type)).to include(a_string_starting_with("application/pdf"))
    expect(mail.html_part.body.to_s).to include("Dear Devon,", "June 19 · New lighting rig", "$350.00", "EIN 36-4471902", "Marguerite Abara, Managing Director")

    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs { post manage_send_donation_letters_path(year: year) }
    expect(ActionMailer::Base.deliveries).to be_empty
    expect(flash[:alert]).to include("has been sent")

    perform_enqueued_jobs { post manage_send_donation_letters_path(year: year, donor: "devon@example.com") }
    expect(ActionMailer::Base.deliveries.size).to eq(1)
    perform_enqueued_jobs { post manage_send_donation_letters_path(year: year, donor: "name:tomasz reyes") }
    expect(flash[:alert]).to include("no email address")
  end

  it "sends a test to whoever asks, opens a letter as a PDF, and prints the ones with no email" do
    sign_in
    perform_enqueued_jobs { post manage_test_donation_letter_path(year: year, donor: "devon@example.com") }
    expect(ActionMailer::Base.deliveries.last.to).to eq([ owner.email_address ])
    expect(org.donation_letters.count).to eq(0)

    get manage_donation_letter_path(year: year, donor: "devon@example.com")
    expect(response.media_type).to eq("application/pdf")
    expect(response.body).to start_with("%PDF")
    get manage_print_donation_letters_path(year: year)
    expect(response.media_type).to eq("application/pdf")
    get manage_donation_letter_path(year: year, donor: "grants@example.org")
    expect(response).to redirect_to(manage_donation_letters_path(year: year))
  end

  it "uses the organization's own opening words once it writes some, and carries no tax sentence for a kind whose receipts have none" do
    sign_in
    patch manage_donation_letter_text_path(year: year), params: { letter_message: "You kept the lights on this year. Thank you." }
    expect(org.nonprofit_profile.reload.letter_message).to eq("You kept the lights on this year. Thank you.")
    org.nonprofit_status.answer!(true, by: owner, details: { kind: "other" })
    get manage_donation_letters_path(year: year, donor: "devon@example.com")
    letter = Nokogiri::HTML(response.body).at_css("[data-letter-preview]").text.squish
    expect(letter).to include("You kept the lights on this year. Thank you.")
    expect(letter).not_to include("501(c)(3)", "EIN")
    patch manage_donation_letter_text_path(year: year), params: { letter_message: " " }
    expect(org.nonprofit_profile.reload.letter_message).to be_nil
  end

  it "is a nonprofit's only" do
    org.nonprofit_status.answer!(false, by: owner)
    sign_in
    get manage_donation_letters_path
    expect(response).to redirect_to(manage_ticket_donations_path)
  end
end
