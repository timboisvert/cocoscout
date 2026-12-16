# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261215020000_tall_headshots_show_from_the_top")

# Tim, 2026-12-15: "Yes, all of them." The tall headshots already on
# CocoScout are shown from the top, and nothing else about any changes.
RSpec.describe TallHeadshotsShowFromTheTop, :headshot_pictures do
  include ActiveJob::TestHelper

  let(:person) { create(:person) }

  # One from before frames: storage has measured it, unless said otherwise.
  def headshot(width, height, measured: true)
    file = picture_of_someone(size: [ width, height ], at: [ width / 2, 200 ])
    person.profile_headshots.new.tap do |made|
      made.image.attach(io: StringIO.new(File.binread(file)), filename: "headshot.jpg", content_type: "image/jpeg")
      made.save!
      made.image.blob.update!(metadata: { identified: true }.merge(measured ? { width: width, height: height, analyzed: true } : {}))
      made.update_column(:frame, nil)
      clear_enqueued_jobs
    end
  end

  def migrate!(way = :up) = ActiveRecord::Migration.suppress_messages { described_class.new.public_send(way) }

  it "shows a tall one from its top, exactly as a new one would be" do
    tall = headshot(800, 1400)
    before = tall.reload.updated_at
    migrate!

    new_one = HeadshotFrame.place(picture_of_someone(size: [ 800, 1400 ], at: [ 400, 200 ]))
    expect(tall.reload.placed.to_h).to eq(new_one.to_h)
    expect(tall.updated_at).to eq(before)
    expect(ProfileHeadshotPicturesJob).to have_been_enqueued.with(tall, place: false).once
  end

  it "leaves a wide one, a square one, and one of the frame's own shape as they are" do
    others = [ headshot(1400, 800), headshot(900, 900), headshot(800, 1000) ]
    migrate!

    expect(others.map { |each| each.reload.frame }).to all(be_nil)
    expect(ProfileHeadshotPicturesJob).not_to have_been_enqueued
  end

  it "never moves one a performer has placed" do
    placed = headshot(800, 1400)
    placed.update!(frame: HeadshotFrame.by_hand(left: 0.1, top: 0.3, width: 0.6, of_width: 800, of_height: 1400).to_h)
    before = placed.reload.frame
    migrate!
    expect(placed.reload.frame).to eq(before)
    migrate!(:down)
    expect(placed.reload.frame).to eq(before)
  end

  it "has the job place one that storage never measured, after the servers know the job" do
    tall = headshot(800, 1400, measured: false)
    migrate!
    expect(tall.reload.frame).to be_nil
    expect(ProfileHeadshotPicturesJob).to have_been_enqueued.with(tall, place: true).at(be_within(1.minute).of(1.hour.from_now))

    ProfileHeadshotPicturesJob.perform_now(tall, place: true)
    expect(tall.reload.placed.crop).to eq([ 0, 0, 800, 1000 ])
  end

  it "goes back to the middle when it is undone, and can be run twice" do
    tall = headshot(800, 1400)
    2.times { migrate! }
    expect(tall.reload.placed.top).to eq(0)
    migrate!(:down)
    expect(tall.reload.frame).to be_nil
  end
end
