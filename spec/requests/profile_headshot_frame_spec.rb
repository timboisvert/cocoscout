# frozen_string_literal: true

require "rails_helper"

# "Move it in its frame" (screens 55 and 56): a headshot a tall one is shown from its
# top when it is added, the performer can move any, and every page shows it so.
RSpec.describe "A headshot in its frame", :headshot_pictures, type: :request do
  include ActiveJob::TestHelper

  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address, name: "Dana Morris", public_key: "danamorris") }
  let(:turbo) { { "Accept" => "text/vnd.turbo-stream.html" } }

  before { post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" } }

  def add!(path, to: person)
    patch update_profile_path(to), headers: turbo,
          params: { person: { profile_headshots_attributes: { "0" => { category: "theatrical", image: Rack::Test::UploadedFile.new(path, "image/jpeg") } } } }
    to.reload.profile_headshots.order(:id).last
  end

  def wide(**options) = picture_of_someone(size: [ 1800, 1000 ], at: [ 250, 450 ], **options)

  def tall = picture_of_someone(size: [ 1000, 1800 ], at: [ 500, 300 ])

  def size_of(variant) = variant.processed.download.then { |data| Vips::Image.new_from_buffer(data, "").size }

  it "is placed when it is added, and shown that way on every page" do
    headshot = add!(tall)

    expect(headshot.placed.crop).to eq([ 0, 0, 1000, 1250 ])
    expect(size_of(person.safe_headshot_variant(:thumb))).to eq([ 80, 100 ])
    expect(size_of(headshot.picture(resize_to_limit: [ 400, 500 ]))).to eq([ 400, 500 ])
    # The picture itself is whole.
    expect(size_of(headshot.image.variant(resize_to_limit: [ 180, 180 ]))).to eq([ 100, 180 ])

    get "/danamorris"
    expect(response).to have_http_status(:ok)
    shown = Nokogiri::HTML(response.body).at_css("[data-top] img")["src"]
    expect(shown).to include(headshot.picture(resize_to_limit: [ 1200, 1500 ]).variation.key)
  end

  it "is turned the right way up before it is cut, when the phone was held on its side" do
    headshot = add!(picture_of_someone(size: [ 1800, 1000 ], at: [ 300, 500 ], turned: 6))
    expect(headshot.placed.crop).to eq([ 0, 0, 1000, 1250 ])

    shown = Vips::Image.new_from_buffer(headshot.picture(resize_to_limit: [ 400, 500 ]).processed.download, "")
    expect(shown.size).to eq([ 400, 500 ])
    # The face, 300 down from the top once it is turned, is where it should be: skin, not wall.
    red, _, blue = shown.getpoint(200, 120)
    expect(red - blue).to be > 50
    # Storage measures it the same way round, which is what the older ones go by.
    headshot.image.blob.analyze
    expect(headshot.image.blob.metadata.values_at("width", "height")).to eq([ 1000, 1800 ])
  end

  it "has its small pictures made ahead of the first page they are on" do
    headshot = nil
    expect { headshot = add!(tall) }.to have_enqueued_job(ProfileHeadshotPicturesJob)

    ProfileHeadshotPicturesJob.perform_now(headshot)
    expect(headshot.image.blob.variant_records.count).to be >= ProfileHeadshot::SIZES.size
  end

  it "is placed by the job when the picture was not on this machine to look at" do
    path = tall
    headshot = person.profile_headshots.new
    headshot.image.attach(io: StringIO.new(File.binread(path)), filename: "headshot.jpg", content_type: "image/jpeg")
    headshot.save!
    expect(headshot.frame).to be_nil

    perform_enqueued_jobs { ProfileHeadshotPicturesJob.perform_later(headshot, place: true) }
    expect(headshot.reload.placed.crop).to eq([ 0, 0, 1000, 1250 ])
  end

  it "moves where the performer puts it, and says so in the window the next time it opens" do
    headshot = add!(wide)

    patch frame_headshot_path(headshot), headers: turbo, params: { frame: { left: "0.5", top: "0", width: "0.4" } }

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Headshot saved", 'target="headshots"')
    expect([ headshot.reload.placed.crop, headshot.placed.by_hand? ]).to eq([ [ 900, 0, 720, 900 ], true ])
    get profile_section_path("headshots")
    item = Nokogiri::HTML(response.body).css("[data-frame-url]").first
    expect(item.text.squish).to eq("Move it in its frame")
    expect([ item["data-frame-url"], item["data-frame-left"], item["data-frame-width"] ]).to eq([ frame_headshot_path(headshot), "0.5", "0.4" ])
  end

  it "can be moved on a headshot with no frame, which is cut from the middle until then" do
    headshot = add!(wide)
    expect(headshot.frame).to be_nil
    expect(size_of(headshot.picture(:thumb))).to eq([ 100, 56 ])

    patch frame_headshot_path(headshot), headers: turbo, params: { frame: { left: "0", top: "0", width: "0.4" } }
    expect(headshot.reload.placed.crop).to eq([ 0, 0, 720, 900 ])
  end

  it "leaves the headshots in the order they were added" do
    ids = 3.times.map { add!(wide).id }

    patch frame_headshot_path(ids.first), headers: turbo, params: { frame: { left: "0.5", top: "0", width: "0.4" } }
    post set_primary_headshot_path(ids.second), headers: turbo

    get profile_section_path("headshots")
    expect(Nokogiri::HTML(response.body).css("[data-frame-url]").map { |item| item["data-frame-url"] }.uniq).to eq(ids.map { |id| frame_headshot_path(id) })
    expect(person.reload.profile_headshots.map(&:id)).to eq(ids)
  end

  it "is the second profile's own, and nobody else's to move" do
    second = create(:person, user: user, email: "stage@example.com", name: "Dana Star")
    mine = add!(wide, to: second)
    patch frame_headshot_path(mine), headers: turbo, params: { frame: { left: "0.5", top: "0", width: "0.4" } }
    expect(mine.reload.placed.left).to eq(900)
    expect(response.body).to include(update_profile_path(second))

    theirs = create(:person).profile_headshots.new
    theirs.image.attach(io: StringIO.new(File.binread(wide)), filename: "headshot.jpg", content_type: "image/jpeg")
    theirs.save!
    patch frame_headshot_path(theirs), headers: turbo, params: { frame: { left: "0.5", top: "0", width: "0.4" } }
    expect(response).to have_http_status(:not_found)
    expect(theirs.reload.frame).to be_nil
  end

  it "changes nothing for a frame that is not numbers" do
    headshot = add!(tall)
    before = headshot.frame

    patch frame_headshot_path(headshot), headers: turbo, params: { frame: { left: "abc", width: "0.4" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(headshot.reload.frame).to eq(before)
  end

  it "does not keep the last picture's frame when the picture is another one" do
    headshot = add!(tall)
    expect(headshot.frame).to be_present
    headshot.image.attach(io: File.open(picture_of_someone(size: [ 800, 1000 ], at: [ 400, 400 ])), filename: "near.jpg", content_type: "image/jpeg")
    expect(headshot.reload.frame).to be_nil
  end
end
