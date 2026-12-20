# frozen_string_literal: true

require "rails_helper"

# A sign-up for every date that is turned off or archived (1.5.3): its link
# offers no dates and promises no opening; it says sign-ups aren't open.
RSpec.describe "A turned-off sign-up's link", type: :request do
  let(:password) { "Password123!" }
  let(:org) { create(:organization, :pro) }
  let(:production) { create(:production, organization: org) }
  let(:form) { create(:sign_up_form, :repeated, :with_short_code, production: production, show_registrations: false) }
  let(:performer) { create(:user, password: password) }

  before do
    [ 3, 10 ].each do |days|
      show = create(:show, production: production, date_and_time: days.days.from_now.change(hour: 19, min: 30))
      # A sign-up for every date makes its own instance when the date is added.
      instance = form.sign_up_form_instances.find_by(show: show) || create(:sign_up_form_instance, sign_up_form: form, show: show)
      instance.update!(status: "open", opens_at: 1.day.ago)
    end
    post handle_signin_path, params: { email_address: performer.email_address, password: password }
  end

  it "lists the dates while it is on" do
    get my_sign_up_form_path(form.short_code)
    expect(response.body).to include("Choose a date")
  end

  it "says sign-ups aren't open once it is turned off, with no dates and no opening day" do
    form.update!(active: false)
    get my_sign_up_form_path(form.short_code)
    expect(response).to redirect_to(my_sign_up_inactive_path(form.short_code))
    follow_redirect!
    expect(Nokogiri::HTML(response.body).text.squish).to include("Sign-ups aren't open This sign-up isn't taking anyone right now.")
    expect(response.body).not_to include("Choose a date", "Sign-ups open ", "Add a reminder to my calendar")
  end

  it "says the same once it is archived" do
    form.archive!
    get my_sign_up_form_path(form.short_code)
    expect(response).to redirect_to(my_sign_up_inactive_path(form.short_code))
    follow_redirect!
    expect(response.body).not_to include("Choose a date", "Sign-ups open ")
  end
end
