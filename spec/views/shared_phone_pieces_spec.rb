# frozen_string_literal: true

require "rails_helper"

# The shared phone pieces (V1.1 plan Phase 0b): the sheet, the ⋯ menu and
# the Save bar.
RSpec.describe "Shared phone pieces", type: :view do
  def html(...) = Nokogiri::HTML.fragment(render(...))

  it "draws a sheet: a bottom sheet on a phone, a modal from sm up, with the pink header and a stacked footer" do
    view.lookup_context.prefixes << "shared"
    doc = html(layout: "shared/sheet", locals: { id: "edit-show", title: "Edit show", footer: "<a href='#'>Save</a>".html_safe }) { "Body words" }
    sheet = doc.at_css("#edit-show")
    expect(sheet["class"]).to include("hidden", "items-end", "sm:items-center")
    expect(sheet["data-controller"]).to eq("modal")
    expect(doc.at_css("h3").text).to eq("Edit show")
    expect(doc.at_css(".from-pink-500")).to be_present
    expect(doc.text).to include("Body words", "Save")
  end

  it "draws a ⋯ menu: a dropdown and the same items in a phone sheet, posting non-GET items" do
    items = [ { text: "Edit", path: "/shows/1/edit" }, { text: "Duplicate", path: "/shows/1/duplicate", method: :post } ]
    doc = html(partial: "shared/action_menu", locals: { id: "show-1-actions", items: items })
    expect(doc.at_css('[data-dropdown-target="menu"]').css("a, button").map(&:text).map(&:squish)).to eq(%w[Edit Duplicate])
    expect(doc.at_css("#show-1-actions-sheet")).to be_present
    expect(doc.css("form[action='/shows/1/duplicate']").size).to eq(2)
    expect(doc.to_html).not_to match(/bg-red|text-red/)
  end

  it "draws an item with no path as a button that only runs its action, so the menu can sit inside a form" do
    items = [ { text: "Move up", data: { action: "rows#moveUp" } }, { text: "Edit", path: "/shows/1/edit" } ]
    doc = html(partial: "shared/action_menu", locals: { id: "row-1-actions", items: items, fixed: true })
    buttons = doc.css("button[role='menuitem']")
    expect(buttons.map { |button| [ button["type"], button["data-action"], button.text.squish ] }.uniq).to eq([ [ "button", "click->menu-item#close rows#moveUp", "Move up" ] ])
    # Its menu closes before its own action runs.
    expect(buttons.map { |button| button["data-controller"] }.uniq).to eq([ "menu-item" ])
    expect(doc.css("form")).to be_empty
    expect(doc.at_css("[data-controller='action-menu dropdown']")["data-dropdown-fixed-value"]).to eq("true")
  end

  it "draws nothing for a ⋯ menu with no items" do
    expect(render(partial: "shared/action_menu", locals: { id: "empty", items: [] }).to_s.strip).to be_empty
  end

  it "pins the Save bar to the bottom on a phone and leaves it in the form from sm up" do
    allow(view).to receive(:coco_button_in_the_way?).and_return(false)
    doc = html(layout: "shared/sticky_actions") { "<button>Save</button>".html_safe }
    bar = doc.at_css("[data-sticky-actions]")
    expect(bar["class"]).to include("fixed", "bottom-0", "sm:static")
    expect(bar.text).to include("Save")
  end

  it "leaves room for the Coco button only in app builds that can't move it" do
    allow(view).to receive(:coco_button_in_the_way?).and_return(true)
    expect(html(layout: "shared/sticky_actions") { "x" }.at_css("[data-sticky-actions]")["class"]).to include("pr-[96px]")
    allow(view).to receive(:coco_button_in_the_way?).and_return(false)
    expect(html(layout: "shared/sticky_actions") { "x" }.at_css("[data-sticky-actions]")["class"]).not_to include("pr-[96px]")
  end

  # Tim, 2026-12-21: a cast row's menu "needs to be organized, needs to be
  # hierarchical": whose items they are, and a few of one kind under one word.
  it "labels a menu's items and holds a few of one kind under one word" do
    items = [ { heading: "Veronica Ortiz" }, { text: "Choose someone else", data: { action: "board#choose" } }, { divider: true }, { heading: "Burlesque" },
              { text: "Move", items: [ { text: "Up", data: { action: "rows#moveUp" } }, { text: "Down", data: { action: "rows#moveDown" } } ] } ]
    render partial: "shared/action_menu_items", locals: { items: items, size: :menu }
    page = Nokogiri::HTML(rendered)
    expect(page.css("[data-menu-heading]").map { |heading| heading.text.squish }).to eq([ "Veronica Ortiz", "Burlesque" ])
    group = page.at_css("details[data-menu-sub]")
    expect(group.at_css("summary").text.squish).to eq("Move")
    expect(group.css("button").map { |button| [ button.text.squish, button["data-action"] ] })
      .to eq([ [ "Up", "click->menu-item#close rows#moveUp" ], [ "Down", "click->menu-item#close rows#moveDown" ] ])
  end
end
