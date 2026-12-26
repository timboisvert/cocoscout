# frozen_string_literal: true

# "What this changes", on Organization settings → Nonprofit: what each part
# of CocoScout made of the organization's answer (NonprofitStatus), one line
# each, linking there. The switches for rare things stay where they are
# used; this only reports them. Before the answer is Yes, the same lines
# say what Yes would change, with no links.
class NonprofitHub
  Line = Struct.new(:title, :words, :path, keyword_init: true)

  include Rails.application.routes.url_helpers

  def initialize(organization)
    @organization = organization
    @status = organization.nonprofit_status
  end

  def lines = @status.nonprofit? ? now : would

  private

  # What is true today.
  def now
    [ Line.new(title: "Donation receipts", words: receipt_words, path: manage_ticketing_settings_section_path(section: "donations")),
      Line.new(title: "Books", words: books_words, path: manage_money_books_path) ]
  end

  # What saying Yes would change.
  def would
    [ Line.new(title: "Donation receipts", words: "Say what a donor needs for their taxes, with your EIN"),
      Line.new(title: "Books", words: "Statements in nonprofit wording, and money kept by fund") ]
  end

  def receipt_words
    return "Say tax-deductible#{', with the EIN' if @status.ein}" if @status.deductible?
    return "No tax sentence until the kind is chosen" if @status.kind.nil?

    "No tax sentence: donations are not tax-deductible"
  end

  def books_words
    @organization.books_categories_set_up_at ? "Nonprofit statements" : "Nonprofit wording, once Books is set up"
  end
end
