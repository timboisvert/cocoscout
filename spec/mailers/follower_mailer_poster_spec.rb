# frozen_string_literal: true

require "rails_helper"

# A poster has a small and a large size and no other. A newsletter's "A show"
# block asked for a size that doesn't exist, so the email could not be drawn
# for any production with a poster (found 2026-12-07).
RSpec.describe FollowerMailer, type: :mailer do
  let(:org) { create(:organization, :pro, name: "Stars & Garters", newsletter_reply_to: "box@starsandgarters.example", email_mailing_address: "1 Main St, Chicago, IL 60601") }
  let(:production) { create(:production, organization: org, name: "Boylesque") }
  let(:show) { create(:show, production: production, date_and_time: 5.days.from_now.change(hour: 20)) }

  before do
    poster = production.posters.new(name: "Main")
    poster.image.attach(io: File.open(Rails.root.join("spec/fixtures/files/test_image.png")), filename: "poster.png", content_type: "image/png")
    poster.save!
  end

  it "draws a show block for a date whose production has a poster" do
    email = org.follower_emails.create!(subject: "This week", blocks: [ { "id" => "a1", "type" => "show", "show_id" => show.id } ])

    html = described_class.preview(email, "Sam").message.html_part.body.decoded
    expect(Nokogiri::HTML(html).css("img").map { |image| image["alt"] }).to include("Boylesque")
  end
end
