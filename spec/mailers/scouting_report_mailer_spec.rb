# frozen_string_literal: true

require "rails_helper"

# A reader's copy of The Scouting Report: fitted to them and their
# organization, from its own sender, with a one-click way to stop it.
RSpec.describe ScoutingReportMailer, :scouting do
  let(:maria) { runner("Maria Okafor") }
  let(:sam) { runner("Sam Reyes") }
  let!(:pro) { create(:organization, :pro, name: "Stars & Garters", owner: maria) }
  let!(:producer) { create(:organization, name: "The Holly Problem", owner: sam) }
  let(:email) { ready_issue.tap { |issue| issue.update_columns(status: "sending", sent_at: Time.current) } }

  def copy_for(user, organization)
    email.follower_email_deliveries.create!(user: user, organization: organization, email: user.email_address, status: "queued")
  end

  before do
    3.times { |n| Follower.for!(pro, "fan#{n}@example.com") }
  end

  it "comes from The Scouting Report's own sender, as its own stream, with one-click stop" do
    mail = described_class.issue(copy_for(maria, pro))

    expect(mail.to).to eq([ maria.email_address ])
    expect(mail[:from].value).to include("The Scouting Report from CocoScout")
    expect(mail.reply_to).to eq([ "info@cocoscout.com" ])
    expect(mail.subject).to eq("Newsletters are here")
    expect(mail["X-CocoScout-Stream"].value).to eq("scouting-report")
    stop = ScoutingReport.stop_url(maria, **ActionMailer::Base.default_url_options)
    expect(mail["List-Unsubscribe"].value).to eq("<#{stop}>")
    expect(mail["List-Unsubscribe-Post"].value).to eq("List-Unsubscribe=One-Click")
    expect(html_of(mail)).to include(%(href="#{ERB::Util.html_escape(stop)}")).and include("Stop getting The Scouting Report")
    expect(html_of(mail)).to include("123 Example St, Chicago, IL 60601")
  end

  it "sends on the newsletters' domain with that domain's own key, and never puts the key on the message" do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("FOLLOWERS_MAIL_DOMAIN").and_return("news.example.test")
    allow(ENV).to receive(:[]).with("FOLLOWERS_MAILGUN_API_KEY").and_return("key-for-the-spec")

    mail = described_class.issue(copy_for(maria, pro))
    expect(mail.from).to eq([ "news@news.example.test" ])
    expect(mail.delivery_method.settings[:api_key]).to eq("key-for-the-spec") if mail.delivery_method.respond_to?(:settings) && mail.delivery_method.settings.key?(:api_key)
    expect(mail.to_s).not_to include("key-for-the-spec")
  end

  it "is written for the reader: their name, their organization, its numbers, and the paragraphs for its plan" do
    html = html_of(described_class.issue(copy_for(maria, pro)))
    expect(html).to include("Hi Maria, here is what is new for Stars &amp; Garters and 3 followers.")
    expect(html).to include("Only on Pro").and include("You get The Scouting Report because you run Stars &amp; Garters on CocoScout.")
    expect(html).not_to include("Only on Producer")

    other = html_of(described_class.issue(copy_for(sam, producer)))
    expect(other).to include("Hi Sam, here is what is new for The Holly Problem and your followers.")
    expect(other).to include("Only on Producer")
    expect(other).not_to include("Only on Pro:")
  end

  it "opens a feature inside the reader's own organization, and counts every link but the one that stops it" do
    delivery = copy_for(maria, pro)
    mail = described_class.issue(delivery)
    html = html_of(mail)

    links = email.follower_email_links.pluck(:url)
    expect(links).to include(a_string_ending_with("/scouting-report/open/newsletters?o=#{pro.id}"), "https://guides.example.org/guide")
    expect(links.grep(%r{/scouting-report/stop/})).to be_empty
    expect(html).to include("/e/c/#{FollowerEmailTracking.token_for(delivery.id)}/").and include("/e/o/#{FollowerEmailTracking.token_for(delivery.id)}")
    expect(mail.text_part.body.decoded).to include("THE SCOUTING REPORT").and include("Open Newsletters: ").and include("Stop getting The Scouting Report: ")
  end

  it "draws Coco coming out of the top of the name card, never beside or under it" do
    html = html_of(described_class.preview(email))
    band, card = html.index("cocoscout_email"), html.index("News for CocoScout Producers")
    expect(band).to be < card
    expect(html).to match(/padding:22px 28px 0;[^"]*background-color:#fdf2f8/)
    expect(html).to include("display:block;margin:0 auto;width:120px")
    # A whole address: a mail app can't fetch a path.
    expect(html).to match(%r{<img src="http://example\.com/assets/cocoscout_email[^"]*\.png"})
  end

  it "previews as a reader with no organization: fallback words, no plan-only paragraphs, nothing counted" do
    mail = described_class.preview(email, first_name: "Tim", dark: true)
    html = html_of(mail)
    expect(html).to include("Hi Tim, here is what is new for your organization and your followers.")
    expect(html).not_to include("Only on Pro")
    expect(html).to include("#111111")
    expect(html).not_to include("/e/c/")
    expect(html).to include("/scouting-report/open/newsletters")
    expect(email.follower_email_links).to be_empty
  end

  it "draws an issue's blocks for the website with no reader and nothing counted" do
    html = described_class.web_html(email)
    expect(html).to include("The Scouting Report").and include("Hi there, here is what is new for your organization and your followers.")
    expect(html).to include("Newsletters are here").and include("A penny per email").and include("/scouting-report/open/newsletters")
    expect(html).not_to include("Only on Pro")
    expect(html).not_to include("/e/c/")
    expect(html).not_to include("<html")
  end
end
