# frozen_string_literal: true

require "rails_helper"

# What's new, written in superadmin (Tim, 2026-12-15).
RSpec.describe "Superadmin: What's new", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let!(:superadmin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first, password: password) }
  let!(:reader) { create(:user, password: password, last_seen_at: 1.day.ago) }
  let(:words) { { title: "Sign in with a code", body: "<div>We send you a code.</div>", audience: "performers", opens: "nothing", icon: "key", on_home: "1", home_days: "7", notify: "0" } }

  def sign_in(who = superadmin) = post(handle_signin_path, params: { email_address: who.email_address, password: password })
  def create_it(show: "draft", shows_at: nil, **given) = post(create_superadmin_whats_new_item_path, params: { whats_new_item: words.merge(given), show: show, shows_at: shows_at })
  def told = Notification.where(kind: "whats_new")

  it "is for superadmins only" do
    sign_in(reader)
    get superadmin_whats_new_path
    expect(response).to redirect_to(my_dashboard_path)
    expect { create_it(show: "now") }.not_to change(WhatsNewItem, :count)
  end

  context "when signed in as one" do
    before { sign_in }

    it "starts a new item at 7 days, and takes 14, 30, or a number" do
      get new_superadmin_whats_new_item_path
      expect(Nokogiri::HTML(response.body).at_css("input[name='whats_new_item[home_days]'][checked]")["value"]).to eq("7")

      create_it(home_days: "30")
      create_it(home_days: "other", home_days_other: "21")
      expect(WhatsNewItem.order(:id).pluck(:home_days)).to eq([ 30, 21 ])

      expect { create_it(home_days: "other", home_days_other: "") }.not_to change(WhatsNewItem, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Enter a number of days from 1 to 365.")
    end

    it "keeps a draft out of sight, shows one now, and takes it down again" do
      create_it
      item = WhatsNewItem.sole
      expect(item).to be_draft
      patch superadmin_whats_new_item_path(item), params: { whats_new_item: words, show: "now" }
      expect(item.reload).to be_showing
      get superadmin_whats_new_path
      expect(response.body).to include("Showing", "Sign in with a code")

      post take_down_superadmin_whats_new_item_path(item)
      expect(item.reload).to be_draft
      delete superadmin_whats_new_item_path(item)
      expect(WhatsNewItem.count).to eq(0)
    end

    it "keeps the date of one that is showing when it is changed" do
      item = WhatsNewItem.create!(title: "Old", shows_at: 3.days.ago)
      expect { patch superadmin_whats_new_item_path(item), params: { whats_new_item: words, show: "save" } }.not_to(change { item.reload.shows_at })
      expect(item.title).to eq("Sign in with a code")
    end

    it "shows one on a date, in Central time, and asks for the date when there is none" do
      travel_to Time.utc(2026, 12, 15, 18) do
        create_it(show: "date", shows_at: "2026-12-20T09:00")
        expect(WhatsNewItem.sole.shows_at).to eq(Time.utc(2026, 12, 20, 15))
        expect(WhatsNewItem.sole).to be_scheduled
        create_it(show: "date", shows_at: "")
        expect(response.body).to include("Choose a date and a time.")
      end
    end

    it "asks for a title, and for a whole web address" do
      create_it(title: "", opens: "place", place: "", web_address: "javascript:alert(1)")
      expect(WhatsNewItem.count).to eq(0)
      expect(response.body).to include("Enter a title.", "Enter a whole web address")
      create_it(opens: "place", place: "", web_address: "https://example.com/new")
      expect(WhatsNewItem.sole.destination).to eq("https://example.com/new")
      create_it(opens: "launch_page")
      expect(response.body).to include("Choose a launch page.")
    end

    it "draws the item as a reader would see it" do
      post superadmin_whats_new_preview_path, params: { whats_new_item: words.merge(body: "At {{their address}}", opens: "launch_page", launch_page: "public_profiles") }
      expect(response.body).to include("The card on Home", "cocoscout.com/danamorris", "See how it works")
      expect(WhatsNewItem.count).to eq(0)
    end

    it "sends its notification once, to everyone who has come in, and never again" do
      never_came = create(:user, last_seen_at: nil)
      perform_enqueued_jobs { create_it(show: "now", notify: "1") }
      item = WhatsNewItem.sole
      expect(told.pluck(:user_id)).to include(reader.id)
      expect(told.pluck(:user_id)).not_to include(never_came.id)
      expect(told.find_by(user: reader)).to have_attributes(title: "Sign in with a code", path: open_whats_new_path(item))

      expect do
        perform_enqueued_jobs do
          patch superadmin_whats_new_item_path(item), params: { whats_new_item: words.merge(notify: "1"), show: "save" }
          post take_down_superadmin_whats_new_item_path(item)
          patch superadmin_whats_new_item_path(item), params: { whats_new_item: words.merge(notify: "1"), show: "now" }
        end
      end.not_to change(told, :count)
    end

    it "sends nothing when the date was changed or the item was taken down first" do
      create_it(show: "date", shows_at: 1.day.from_now.in_time_zone(Superadmin::WhatsNewController::ZONE).strftime("%Y-%m-%dT%H:%M"), notify: "1")
      item = WhatsNewItem.sole
      first = item.shows_at.to_i
      item.update!(shows_at: 2.days.from_now)
      travel 25.hours
      WhatsNewNotifyJob.perform_now(item.id, first)
      item.update!(shows_at: nil)
      WhatsNewNotifyJob.perform_now(item.id, first)
      expect(told.count).to eq(0)
    end

    it "counts who saw, opened, and dismissed it" do
      item = WhatsNewItem.create!(title: "Counted", opens: "place", place: "my_profile", shows_at: 1.day.ago)
      WhatsNewView.mark!(reader, item, :seen_at, :opened_at)
      WhatsNewView.mark!(superadmin, item, :seen_at)
      get superadmin_whats_new_path
      row = Nokogiri::HTML(response.body).at_css("[data-item='#{item.id}']")
      expect(%w[seen_at opened_at dismissed_at].map { |what| row.at_css("[data-count='#{what}']").text[/\d+/] }).to eq(%w[2 1 0])
    end
  end
end
