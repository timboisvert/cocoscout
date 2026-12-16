# frozen_string_literal: true

require "rails_helper"

RSpec.describe VenueLookalike do
  def venue(name, address = "100 Main St", **more) = create(:venue, name: name, address1: address, city: "Evanston", state: "IL", postal_code: "60201", **more)

  it "asks about two places at one address, once, and not again after an answer" do
    venue("Starlight Cabaret")
    second = venue("Harbor Coffee", "100 Main Street, Floor 2")
    pair = described_class.look_for(second).sole
    expect(pair.reason).to eq("Same address")
    expect(described_class.look_for(second)).to be_empty

    pair.answer!("different", by: create(:user))
    described_class.look_for(second)
    expect(described_class.waiting).to be_empty
    expect(described_class.count).to eq(1)
  end

  it "asks about similar names near each other, and says how near" do
    venue("Starlight Cabaret", "2210 W Harbor St", lat: 42.0400, lng: -87.6900)
    near = venue("The Starlight", "2300 W Harbor St", lat: 42.0400, lng: -87.6915)
    far = venue("Starlite Cabaret", "9 Elm St", lat: 42.1400, lng: -87.6900)
    expect(described_class.look_for(near).map(&:reason)).to eq([ "Similar names, one block apart" ])
    expect(described_class.look_for(far)).to be_empty
  end

  it "asks about one name twice in a city, wherever they are" do
    venue("Comedy Vault", "1 Main St")
    expect(described_class.look_for(venue("The Comedy Vault", "90 Elm St")).map(&:reason)).to eq([ "Same name, both in Evanston" ])
  end

  it "drops a question once the address is corrected" do
    venue("Starlight Cabaret")
    second = venue("Harbor Coffee")
    described_class.look_for(second)
    second.update!(address1: "7 Oak St")
    described_class.look_for(second)
    expect(described_class.count).to eq(0)
  end

  it "knows rooms that differ by a space or a letter from rooms that differ by a number" do
    expect(VenueWords.similar_rooms?("Main Stage", "Mainstage")).to be(true)
    expect(VenueWords.similar_rooms?("Rouge Room", "The Rouge")).to be(true)
    expect(VenueWords.similar_rooms?("Studio 1", "Studio 2")).to be(false)
    expect(VenueWords.similar_rooms?("Mainstage", "Rouge Room")).to be(false)
  end

  it "notifies CocoScout of what it finds, once" do
    tim = create(:user, email_address: User::SUPERADMIN_EMAILS.first)
    SuperadminTemplates.ensure!
    venue("The Annoyance Theatre")
    second = venue("Annoyance Chicago")
    2.times { VenueLookalikesJob.perform_now("venue", second.id) }
    expect(tim.notifications.sole).to have_attributes(title: "2 venues might be the same place: The Annoyance Theatre and Annoyance Chicago", path: "/superadmin/venues")
  end
end
