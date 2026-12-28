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
      Line.new(title: "Books", words: books_words, path: manage_money_books_path),
      Line.new(title: "Sales tax on tickets", words: sales_tax_words, path: manage_ticket_tax_exemption_path),
      Line.new(title: "Form 990", words: form_990_words, path: manage_money_board_path),
      Line.new(title: "Roles", words: roles_words, path: section_manage_organization_path(@organization, section: "team")),
      Line.new(title: "Benefit tickets", words: benefit_words, path: manage_ticketing_settings_section_path(section: "tax")) ]
  end

  # What saying Yes would change.
  def would
    [ Line.new(title: "Donation receipts", words: "Say what a donor needs for their taxes, with your EIN"),
      Line.new(title: "Books", words: "Statements in nonprofit wording, and money kept by fund"),
      Line.new(title: "Sales tax on tickets", words: "Say whether your ticket sales are exempt"),
      Line.new(title: "Form 990", words: "The year laid out in the form's order, and a board packet"),
      Line.new(title: "Roles", words: "Board member and Fundraising, for your team"),
      Line.new(title: "Benefit tickets", words: "Part of a ticket's price can be a donation") ]
  end

  def receipt_words
    return "Say tax-deductible#{', with the EIN' if @status.ein}" if @status.deductible?
    return "No tax sentence until the kind is chosen" if @status.kind.nil?

    "No tax sentence: donations are not tax-deductible"
  end

  def books_words
    funds = @organization.funds.where(archived_at: nil).count
    words = @organization.books_categories_set_up_at ? "Nonprofit statements" : "Nonprofit wording, once Books is set up"
    funds.positive? ? "#{words} · #{funds} #{'fund'.pluralize(funds)}" : words
  end

  def sales_tax_words
    exemption = TicketTaxExemption.new(@organization)
    if exemption.all?
      certificate = @status.certificate
      [ "Exempt", ("in #{certificate.state_name}" if certificate&.state_name.present?),
        ("until #{certificate.expires_on.strftime('%B %-d, %Y')}" if certificate&.expires_on) ].compact.join(" ")
    elsif exemption.some?
      "Some dates are exempt and some are not"
    else
      "Collected, as your box office sets it"
    end
  end

  def form_990_words
    return "Not filed by an organization like yours; the numbers are still here" unless @status.files_990?

    summary = Form990Summary.new(@organization)
    "#{summary.form_name.delete_prefix('Form ')}, due #{summary.due_on.strftime('%B %-d, %Y')}"
  end

  def roles_words
    board = BoardPacket.board(@organization).size
    board.zero? ? "Board member and Fundraising can be given to your team" : "#{board} #{board == 1 ? 'person is a board member' : 'people are board members'}"
  end

  def benefit_words
    TicketingProfile.for(@organization).benefit_tickets_enabled? ? "Enabled: part of a ticket's price can be a donation" : "Not enabled. It is enabled in Ticketing settings."
  end
end
