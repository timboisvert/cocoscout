# frozen_string_literal: true

# The rows on the organization's Sign-ups page (/manage/signups): one per
# sign-up form or audition (Tim, 2026-11-20), auditions for the organization
# itself among them (1.5.3, Tim 2026-12-19).
#
# Each row is current (open, paused, scheduled, or full) or closed.
class SignupsOverview
  Row = Data.define(:kind, :production, :record, :title, :line, :status, :status_tone, :review_count, :notify_count, :path, :closed) do
    def form? = kind == :form
    def audition? = kind == :audition
  end

  CURRENT_FORM_STATES = %i[accepting full scheduled updating initializing].freeze

  attr_reader :rows

  # path_for: a lambda (kind, record) -> path, so the routes stay in the
  # controller. auditions: the auditions this person can open.
  def initialize(productions:, auditions:, to_review:, path_for:)
    @productions = productions
    @auditions = auditions
    @review_counts = to_review.to_h { |i| [ i.cycle.id, i.count ] }
    @path_for = path_for
    @rows = (audition_rows + form_rows).sort_by { |r| [ r.closed ? 1 : 0, r.audition? ? 0 : 1, r.title.downcase ] }
  end

  def current = rows.reject(&:closed)
  def closed = rows.select(&:closed)

  private

  def form_rows
    SignUpForm.where(production: @productions).not_archived
              .includes(:production, { sign_up_form_instances: [ :show, { sign_up_slots: :sign_up_registrations } ] },
                        { sign_up_slots: :sign_up_registrations })
              .map { |form| form_row(form) }
  end

  def form_row(form)
    status = form.current_status
    state = status[:state]
    next_date = status.dig(:next_event, :show_date) || status[:event_date]
    upcoming = next_date.present? && next_date > Time.current
    current = CURRENT_FORM_STATES.include?(state) || status[:accepting_registrations] || (state == :paused && upcoming)

    words, tone =
      if !current then [ "Closed", :gray ]
      elsif state == :paused then [ "Paused", :gray ]
      elsif state == :full then [ "Full", :amber ]
      elsif state == :scheduled then [ "Scheduled", :amber ]
      elsif status[:accepting_registrations] then [ "Open", :green ]
      else [ status[:label], :gray ]
      end

    dates = form.sign_up_form_instances.size
    # A sign-up for every date of a kind says the kind ("Every open mic").
    kinds = form.event_matching == "event_types" ? Array(form.event_type_filter).compact_blank : []
    every = kinds.any? ? "Every #{kinds.map { |k| k.to_s.humanize(capitalize: false) }.to_sentence(two_words_connector: ' and ', last_word_connector: ', and ')}" : "Every date"
    kind = form.single_event? ? "One date" : (form.repeated? ? every : "#{dates} #{'date'.pluralize(dates)}")
    detail =
      if !current then nil
      elsif upcoming && status[:total_registrations].to_i.positive? then "#{next_date.strftime('%A, %B %-d')} · #{status[:total_registrations]} signed up"
      elsif upcoming then next_date.strftime("%A, %B %-d")
      elsif status[:total_registrations].to_i.positive? then "#{status[:total_registrations]} signed up"
      end

    Row.new(kind: :form, production: form.production, record: form, title: form.name,
            line: [ "Sign-up", kind, detail ].compact.join(" · "), status: words, status_tone: tone,
            review_count: 0, notify_count: 0, path: @path_for.call(:form, form), closed: !current)
  end

  def audition_rows
    @auditions.includes(:production).to_a.map { |audition| audition_row(audition) }
  end

  def audition_row(audition)
    state = audition.active ? audition.timeline_status : :closed
    words, tone =
      case state
      when :open then [ "Open", :green ]
      when :upcoming then [ "Scheduled", :amber ]
      when :paused then [ "Paused", :gray ]
      else [ "Closed", :gray ]
      end
    when_words =
      case state
      when :open then audition.closes_at ? "Open until #{audition.closes_at.strftime('%B %-d')}" : "Open"
      when :upcoming then "Opens #{audition.opens_at.strftime('%B %-d')}"
      when :paused then "Paused"
      else audition.closes_at ? "Closed #{audition.closes_at.strftime('%B %-d')}" : "Closed"
      end

    requests = audition.audition_requests.active.count
    decided = audition.audition_decisions.count
    to_notify = audition.audition_decisions.to_notify.count
    review = @review_counts[audition.id].to_i
    counts = [ ("#{requests} #{'audition request'.pluralize(requests)}" if state != :closed && requests.positive?),
               ("#{review} to review" if review.positive?),
               ("#{decided} decided" if state == :closed && decided.positive?),
               ("#{to_notify} to notify" if to_notify.positive?) ].compact
    how = AuditionPagesHelper::HOW.dig(audition.auditions_by, 0)
    line = [ "Audition", how, ("For the organization" unless audition.production) ].compact.join(" · ")

    Row.new(kind: :audition, production: audition.production, record: audition, title: audition.display_name,
            line: "#{line}\n#{([ when_words ] + counts).join(' · ')}", status: words, status_tone: tone,
            review_count: review, notify_count: to_notify, path: @path_for.call(:audition, audition), closed: state == :closed && to_notify.zero?)
  end
end
