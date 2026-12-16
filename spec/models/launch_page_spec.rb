# frozen_string_literal: true

require "rails_helper"

# The launch pages superadmin can choose from, and their folders.
RSpec.describe LaunchPage do
  it "lists every page that has a folder, and has a folder for every page it lists" do
    folders = Rails.root.glob("app/views/launch_pages/*/").map { |folder| folder.basename.to_s }
    expect(described_class.all.map(&:key)).to match_array(folders)
  end

  it "has the page and its three pictures in each folder" do
    described_class.all.each do |page|
      files = Rails.root.glob("app/views/launch_pages/#{page.key}/*").map { |file| file.basename.to_s }
      expect(files).to include("show.html.erb", "_thumb.html.erb", "_card.html.erb", "_picture.html.erb")
      expect(WhatsNewHelper::WHATS_NEW_ICONS).to include(page.icon)
    end
  end

  it "has a drawing for every icon an item can have" do
    expect(WhatsNewHelper::WHATS_NEW_ICONS.keys).to match_array(WhatsNewItem::ICONS)
  end
end
