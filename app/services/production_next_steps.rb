# frozen_string_literal: true

# What a new production still needs, listed on its page until each one is
# done or isn't needed (Tim, 2026-12-16): dates, casting, tickets, and pay.
# Only a production made from the New production window has the list
# (productions.next_steps); it goes once nothing is left.
class ProductionNextSteps
  Step = Struct.new(:key, :title, :done, :words, :action, :path, :skip, keyword_init: true)

  include Rails.application.routes.url_helpers

  attr_reader :production

  def initialize(production)
    @production = production
  end

  def show? = production.next_steps? && production.type_in_house? && steps.any? { |step| !step.done }

  def steps
    @steps ||= [ dates, casting, tickets, pay ].compact
  end

  # The first step still to do is the one drawn as the main button
  def next_key = steps.find { |step| !step.done }&.key

  private

  def dates
    first = production.shows.where(canceled: [ false, nil ]).order(:date_and_time).first
    if first
      Step.new(key: :dates, title: "Dates", done: true, action: "Change", path: manage_shows_path(production_id: production.id),
               words: "#{'Starts ' if production.shows.where(canceled: [ false, nil ]).many?}#{first.date_and_time.strftime('%A, %B %-d, %Y, at %-l:%M %p')}")
    else
      Step.new(key: :dates, title: "Dates", done: false, action: "Add dates", path: manage_shows_wizard_path(production), words: "Add the dates it runs.")
    end
  end

  def casting
    case production.casting_state
    when :not_set_up
      Step.new(key: :casting, title: "Casting", done: false, action: "Set up casting", path: manage_casting_setup_path(production),
               words: "Choose how you cast it, or that you don’t cast people in this production.")
    when :off
      Step.new(key: :casting, title: "Casting", done: true, action: "Change", path: manage_casting_settings_path(production), words: "You don’t cast people in this production.")
    else
      Step.new(key: :casting, title: "Casting", done: true, action: "Change", path: manage_casting_settings_path(production),
               words: if production.act_based? then "A new lineup for each date."
                      elsif production.cast_for_run? then "The same cast for the whole run."
                      else "The same roles, with different people each date."
                      end)
    end
  end

  def tickets
    tab = edit_manage_production_path(production, tab: ApplicationController.helpers.production_tickets_tab(production))
    words = { "cocoscout" => "Sold on CocoScout.", "elsewhere" => "Sold somewhere else.", "none" => "No tickets." }[production.tickets_mode]
    if words
      Step.new(key: :tickets, title: "Tickets", done: true, action: "Change", path: tab, words: words)
    else
      Step.new(key: :tickets, title: "Tickets", done: false, action: "Set up tickets", path: tab, words: "Choose how people get tickets, and what they cost.")
    end
  end

  # Pay is a paid feature, and only for a production people are cast in.
  def pay
    return unless production.organization.feature_available?(:money) && production.casts_people?

    tab = edit_manage_production_path(production, tab: ApplicationController.helpers.production_edit_tab(production, :pay))
    if !production.pays_performers?
      Step.new(key: :pay, title: "Pay", done: true, action: "Change", path: tab, words: "Performers are not paid.")
    elsif PayoutSchemeDefault.for_production(production).exists?
      Step.new(key: :pay, title: "Pay", done: true, action: "Change", path: tab, words: "A payout calculation is set.")
    else
      Step.new(key: :pay, title: "Pay", done: false, action: "Set up pay", path: tab, words: "Choose how performers are paid.", skip: true)
    end
  end
end
