# frozen_string_literal: true

require "rails_helper"

# Coming back to a sign-up after signing up: the pink box says they're signed
# up for the date, with Change spot and Cancel my spot. A spot that is only a
# number is never shown to them; one with a time or a name is (Tim, 12/19).
RSpec.describe "The signed-up box on a sign-up page", type: :request do
  let(:password) { "Password123!" }
  let(:org) { create(:organization, :pro) }
  let(:production) { create(:production, organization: org) }
  let(:show) { create(:show, production: production, date_and_time: 3.days.from_now.change(hour: 19, min: 30)) }
  let(:form) { create(:sign_up_form, :with_short_code, production: production, show: show) }
  let(:instance) { create(:sign_up_form_instance, sign_up_form: form, show: show) }
  let(:performer) { create(:user, password: password) }

  def sign_up_for(slot)
    post handle_signin_path, params: { email_address: performer.email_address, password: password }
    SignUpSlot.find(slot.id).register!(person: performer.person)
  end

  def box
    Nokogiri::HTML(response.body).at_css("[data-sign-up-mine]")
  end

  it "says the date and offers Change spot and Cancel my spot, never the spot's number" do
    slot = create(:sign_up_slot, sign_up_form: form, sign_up_form_instance: instance, position: 3, name: "3")
    create(:sign_up_slot, sign_up_form: form, sign_up_form_instance: instance, position: 4, name: "4")
    sign_up_for(slot)

    get my_sign_up_form_path(form.short_code, instance_id: instance.id)
    text = box.text.squish
    expect(text).to include("You're signed up for #{show.date_and_time.strftime('%A, %B %-d')}.")
    expect(text).not_to include("for 3", "spot 3", "Spot 3")
    expect(box.css("a, button").map { |el| el.text.squish }).to include("Change spot", "Cancel my spot")
    expect(response.body).to include("Cancel your spot?")
    # Its window has a form of its own, so it sits outside the sign-up form.
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#cancel-my-spot-#{instance.id}")).to be_present
    expect(page.at_css("#sign-up-form #cancel-my-spot-#{instance.id}")).to be_nil

    get my_sign_up_success_path(form.short_code, instance_id: instance.id)
    expect(Nokogiri::HTML(response.body).css("[data-my-spot]")).to be_empty
  end

  it "names a spot that has a time" do
    slot = create(:sign_up_slot, sign_up_form: form, sign_up_form_instance: instance, position: 1, name: "7:30 PM")
    sign_up_for(slot)

    get my_sign_up_form_path(form.short_code, instance_id: instance.id)
    expect(box.text.squish).to include("You're signed up for the 7:30 PM spot.")

    get my_sign_up_success_path(form.short_code, instance_id: instance.id)
    expect(Nokogiri::HTML(response.body).at_css("[data-my-spot]").text.squish).to eq("7:30 PM")
  end
end
