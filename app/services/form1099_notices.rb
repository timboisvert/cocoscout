# frozen_string_literal: true

# Notifies an organization's owner and managers about last year's 1099s
# (Form1099NoticesJob, daily; Tim, 2026-12-28). A notification only, never an
# email, in the words of Form1099Templates. Three in all: one in early January
# to create them, one a week before they are due, and one on the due day.
# What keeps each from being untrue:
#
#   nothing is left to do        each reads Tax::YearEndSteps at the moment it
#                                is sent, and says only what is left
#   it was done meanwhile        the notices nobody has opened are removed
#                                (retract), after each change to a 1099 and
#                                each morning
#   the year isn't over          nothing before January 2
#   it is already late           nothing once the due date has passed
#   the page isn't theirs        only organizations whose plan has Money, and
#                                only the people who can open the 1099s page
#   sent twice                   one of each kind per organization and year: the
#                                notification itself is the record
class Form1099Notices
  TO_CREATE = "forms_1099_to_create"
  DUE_SOON = "forms_1099_due_soon"
  DUE_TODAY = "forms_1099_due_today"
  KINDS = [ TO_CREATE, DUE_SOON, DUE_TODAY ].freeze
  DAYS_BEFORE = 7

  class << self
    def sweep(now: Time.current)
      # They are due by early February, so the rest of the year reads nothing.
      return unless now.to_date.month <= 2

      Organization.find_each do |organization|
        next unless organization.feature_available?(:money)

        today = now.in_time_zone(organization.time_zone.presence || Time.zone.name).to_date
        remind(organization, today)
      rescue StandardError => e
        Rails.logger.error("[Form1099Notices] organization #{organization.id}: #{e.class}: #{e.message}")
      end
    end

    # What was asked for is done: the notices about it that nobody has opened
    # are removed. Opened ones stay.
    def retract(organization, today: Date.current)
      waiting = unread(organization, today.year - 1)
      return unless waiting.exists?

      steps = Tax::YearEndSteps.new(organization, today: today)
      waiting.where(kind: TO_CREATE).delete_all if steps.counts[:create].zero?
      waiting.delete_all unless steps.any?
    end

    def path_for(year)
      Rails.application.routes.url_helpers.manage_money_tax_1099s_path(tax_year: year)
    end

    private

    def remind(organization, today)
      retract(organization, today: today)
      kind = kind_on(today) or return
      return if Notification.exists?(organization: organization, kind: kind, path: path_for(today.year - 1))

      steps = Tax::YearEndSteps.new(organization, today: today)
      return unless kind == TO_CREATE ? steps.counts[:create].positive? : steps.any?

      recipients(organization).each { |user| deliver(user, organization, steps, kind) }
    end

    def kind_on(today)
      days = (Tax::Calendar.nec_due_date(today.year - 1) - today).to_i
      if days.negative? || today.yday == 1 then nil
      elsif days.zero? then DUE_TODAY
      elsif days <= DAYS_BEFORE then DUE_SOON
      else TO_CREATE
      end
    end

    def unread(organization, year)
      Notification.where(organization: organization, kind: KINDS, path: path_for(year), read_at: nil)
    end

    # Who can open the 1099s page: the owner and the managers.
    def recipients(organization)
      ids = organization.organization_roles.where(company_role: "manager").pluck(:user_id) + [ organization.owner_id ]
      User.where(id: ids.compact.uniq).select { |user| organization.manageable_by?(user) }
    end

    def deliver(user, organization, steps, kind)
      path = path_for(steps.year)
      Notifier.deliver(user: user, category: "pay", kind: kind, template_key: kind, path: path, organization: organization,
                       variables: { organization_name: organization.name, tax_year: steps.year, who_needs: steps.who_needs,
                                    still_to_do: steps.still_to_do, due_date: steps.due_on.strftime("%A, %B %-d"), list_url: path })
    rescue StandardError => e
      # One person's notice failing never stops the others'.
      Rails.logger.error("[Form1099Notices] organization #{organization.id} #{kind} to user #{user.id}: #{e.class}: #{e.message}")
      nil
    end
  end
end
