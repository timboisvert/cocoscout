# frozen_string_literal: true

require "rails_helper"

# The Contact button on a performer's public profile (Tim, 2026-12-15): a
# short form, with no account needed. The performer gets a notification and
# an email whose reply goes to the visitor; their own email address and
# phone number are never on the page.
RSpec.describe "Contacting a performer from their public profile", type: :request do
  include ActiveJob::TestHelper

  let(:user) { create(:user) }
  let!(:person) { create(:person, user: user, name: "Dana Morris", phone: "3125550142", headline: "Comic", hide_contact_info: false) }
  let(:words) { { name: "Priya Nair", email: "Priya@Example.com", body: "Hello Dana,\n\nAre you free on Friday?" } }

  before { ActionMailer::Base.deliveries.clear }

  def send_it(website: nil, **fields)
    perform_enqueued_jobs do
      post profile_inquiries_path(person.public_key), params: { profile_inquiry: words.merge(fields), website: website }.compact, as: :turbo_stream
    end
  end

  def page = Nokogiri::HTML(response.body)

  it "puts a button and its window on the page, and never the address or the phone number" do
    get public_profile_path(person.public_key)

    expect(page.at_css("[data-modal-id='contact-window']").text).to include("Contact Dana")
    expect(page.css("#contact-window form input[name='profile_inquiry[name]'], #contact-window form textarea").size).to eq(2)
    expect(response.body).not_to include(person.email, "3125550142", "555-0142", "mailto:", "tel:")
  end

  it "has no button when the performer switched it off, and takes nothing" do
    person.update!(hide_contact_info: true)
    get public_profile_path(person.public_key)
    expect(page.css("#contact-window")).to be_empty

    expect { send_it }.not_to change(ProfileInquiry, :count)
    expect(response).to have_http_status(:not_found)

    person.update!(hide_contact_info: false, public_profile_enabled: false)
    send_it
    expect(response).to have_http_status(:not_found)
  end

  it "notifies the performer, emails them with the reply going to the visitor, and says it was sent" do
    expect { send_it }.to change(ProfileInquiry, :count).by(1)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Your message was sent to Dana", "priya@example.com")
    expect(response.body).not_to include(person.email)

    notification = user.notifications.sole
    expect(notification).to have_attributes(category: "profile", title: "Priya Nair wrote to you from your public profile", path: nil)
    expect(notification.body).to include("Hello Dana,<br><br>Are you free on Friday?", "mailto:priya@example.com")
    expect(notification.body).not_to include("Reply to this email")

    mail = ActionMailer::Base.deliveries.sole
    expect(mail).to have_attributes(to: [ person.email ], reply_to: [ "priya@example.com" ], subject: "Priya Nair wrote to you from your public profile")
    expect(mail.body.encoded).to include("Are you free on Friday?", "Reply to this email to answer Priya Nair at")
  end

  it "opens the whole message from the notification" do
    send_it
    post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" }

    get open_notification_path(user.notifications.sole)
    expect(response).to redirect_to(notification_path(user.notifications.sole))
    follow_redirect!
    expect(response.body).to include("Your public profile", "Are you free on Friday?", "priya@example.com")
  end

  it "follows the performer's switches in Account settings" do
    user.set_notification_switches(email: { "profile" => false })
    user.save!
    send_it
    expect(user.notifications.count).to eq(1)
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it "emails a performer who has no account" do
    person.update!(user: nil)
    send_it
    expect(ActionMailer::Base.deliveries.sole.to).to eq([ person.email ])
    expect(Notification.count).to eq(0)
  end

  it "says what to correct and keeps what was typed" do
    send_it(name: "", email: "priya@", body: "Hello there")

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("Enter your name.", "Enter a whole email address", "Hello there")
    expect(ProfileInquiry.count).to eq(0)
    expect(ActionMailer::Base.deliveries).to be_empty

    send_it(body: " ")
    expect(response.body).to include("Enter a message.")
    send_it(name: "Win now at prizes.com")
    expect(response.body).to include("Enter your name without a web address.")
  end

  it "keeps what a stranger typed as words, with a plain subject line" do
    send_it(name: "Pat O'Brien & Co", body: %(<script>alert(1)</script><a href="https://bad.example">click</a> {{sender_email}}))

    mail = ActionMailer::Base.deliveries.sole
    expect(mail.subject).to start_with("Pat O'Brien & Co wrote to you")
    expect(user.notifications.sole.title).to start_with("Pat O'Brien & Co wrote to you")
    [ (mail.html_part || mail).decoded, user.notifications.sole.body ].each do |html|
      expect(Nokogiri::HTML(html).css("script, a[href='https://bad.example']")).to be_empty
      expect(html).to include("&lt;script&gt;")
    end
  end

  it "can't be made to add a header to the email" do
    send_it(name: "Pat\r\nBcc: everyone@example.com", email: "pat@example.com\r\nBcc: everyone@example.com")
    expect(response).to have_http_status(:unprocessable_content)
    send_it(name: "Pat\r\nBcc: everyone@example")
    expect(ActionMailer::Base.deliveries.sole.bcc).to be_blank
  end

  it "sends the same words once, and answers a script as if it worked" do
    2.times { send_it }
    expect(ProfileInquiry.count).to eq(1)
    expect(ActionMailer::Base.deliveries.size).to eq(1)
    expect(response.body).to include("Your message was sent to Dana")

    send_it(body: "Buy now", website: "https://bad.example")
    expect(response.body).to include("Your message was sent to Dana")
    expect(ProfileInquiry.count).to eq(1)
  end

  it "stops at a day's limit for one performer and for one sender" do
    stub_const("ProfileInquiry::DAILY_LIMIT", 1)
    send_it
    send_it(email: "sam@example.com", body: "Another")
    expect(response).to have_http_status(:too_many_requests)
    expect(page.text).to include("This can't be sent today.")
    expect(response.body).to include("Another")

    ProfileInquiry.update_all(created_at: 2.days.ago)
    stub_const("ProfileInquiry::SENDER_DAILY_LIMIT", 0)
    send_it(body: "Hello again")
    expect(response).to have_http_status(:too_many_requests)
    expect(ProfileInquiry.count).to eq(1)
  end

  it "goes back to the page in a browser without scripts" do
    post profile_inquiries_path(person.public_key), params: { profile_inquiry: words }
    expect(response).to redirect_to(public_profile_path(person.public_key))
    expect(ProfileInquiry.count).to eq(1)
  end
end
