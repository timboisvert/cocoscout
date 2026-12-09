# frozen_string_literal: true

# The emails of a full run's waitlist and a course's next run list
# (CourseWaitlist), in the organization's frame: you're on the list, a spot
# is held for you, the offer passed, and the next run is open. Words from
# the seeded templates (CourseTemplates).
class CourseWaitlistMailer < ApplicationMailer
  skip_before_action :attach_logo

  def joined(entry)
    if entry.course_offering
      settings = CourseWaitlist.settings(entry.production)
      how = if settings.in_line?
        "If a spot opens up, we'll email you a link to register; the spot is held for you for #{hours_words(settings.hold_hours)}."
      else
        "If a spot opens up, #{entry.organization.name} will email you."
      end
      deliver(entry, "course_waitlist_joined", how_offers_work: how)
    else
      deliver(entry, "course_next_run_joined")
    end
  end

  def offer(entry)
    zone = CoursePrices.zone(entry.organization)
    deliver(entry, "course_waitlist_offer", offer_until: entry.offer_expires_at.in_time_zone(zone).strftime("%A, %B %-d at %-l:%M %p"),
                                            register_url: course_place_url(token: entry.token))
  end

  def missed(entry)
    deliver(entry, "course_waitlist_missed")
  end

  # The next run is open: to everyone on the list, with a line about the
  # head start when the run has one.
  def run_open(entry)
    run = entry.course_offering
    zone = CoursePrices.zone(entry.organization)
    line = run.head_start? ? " You can register before everyone else: registration opens to everyone on #{run.head_start_until.in_time_zone(zone).strftime('%A, %B %-d')}." : ""
    deliver(entry, "course_next_run_open", head_start_line: line, register_url: course_place_url(token: entry.token))
  end

  private

  def hours_words(hours)
    hours % 24 == 0 && hours >= 48 ? "#{hours / 24} days" : "#{hours} #{'hour'.pluralize(hours)}"
  end

  def variables(entry)
    run = entry.course_offering
    first = run&.sessions&.first&.date_and_time
    { first_name: entry.first_name, organization_name: entry.organization.name, course_title: run&.title || entry.production.name,
      first_session: first ? first.strftime("%A, %B %-d at %-l:%M %p") : "soon",
      course_url: course_page_url(key: entry.production.public_key), waitlist_url: course_place_url(token: entry.token) }
  end

  def deliver(entry, key, **extra)
    values = variables(entry).merge(extra)
    organization = entry.organization
    @storefront_organization = organization
    @body_html = ContentTemplateService.render_body(key, values.transform_values { |value| ERB::Util.html_escape(value.to_s) })
    mail(to: entry.email, subject: ContentTemplateService.render_subject(key, values),
         from: email_address_with_name("info@cocoscout.com", "#{organization.name} via CocoScout")) do |format|
      format.html { render html: @body_html.html_safe, layout: "mailer" }
    end
  end
end
