# frozen_string_literal: true

# Notifies an organization's owners and managers that a sales tax return is
# coming due (SalesTaxRemindersJob, daily; Tim, 2026-11-28). A notification
# only, never an email, in the words of SalesTaxTemplates.
#
# Two notices per return: one a few days before it is due (the number the
# organization entered, 7 unless it changed it), and one on the due day.
# What keeps each from being untrue:
#
#   it was paid meanwhile        only returns not marked paid, read the moment
#                                the notice is sent; marking it paid removes
#                                the notices nobody has opened (retract)
#   the schedule changed         the due date is worked out from the schedule
#                                as it is now, never one stored earlier
#   nothing was collected        a period with nothing to pay has no notice
#   the period isn't over        only a return whose period has ended
#   it is already overdue        no notice once the due date has passed, so a
#                                schedule entered late never floods old ones
#   reminders are off, or the    skipped
#   tax has no schedule
#   the page isn't theirs        only organizations whose plan has ticketing,
#                                and only people who can open the Sales tax page
#   sent twice                   noted on the schedule, by return and notice,
#                                before anything goes out
class SalesTaxReturnNotices
  KINDS = %w[sales_tax_return_due_soon sales_tax_return_due_today].freeze

  class << self
    def sweep(now: Time.current)
      SalesTaxSchedule.where.not(reminder_days_before: nil).includes(:organization).group_by(&:organization).each do |organization, schedules|
        next unless organization.feature_available?(:ticketing)

        today = now.in_time_zone(organization.time_zone.presence || Time.zone.name).to_date
        to_file = SalesTaxReturns.new(organization, today: today).to_file
        schedules.each do |schedule|
          to_file.select { |r| r.tax_name == schedule.tax_name }.each { |r| remind(schedule, r, today) }
        end
      rescue StandardError => e
        Rails.logger.error("[SalesTaxReturnNotices] organization #{organization.id}: #{e.class}: #{e.message}")
      end
    end

    # A return marked paid: its notices that nobody has opened are removed,
    # so nobody is sent to pay a return that is paid. Opened ones stay.
    def retract(the_return)
      return unless the_return.schedule

      Notification.where(subject: the_return.schedule, kind: KINDS, read_at: nil, path: path_for(the_return)).delete_all
    end

    def path_for(the_return)
      Rails.application.routes.url_helpers.manage_ticket_tax_return_path(period: the_return.period_key, tax: the_return.tax_name)
    end

    private

    def remind(schedule, the_return, today)
      return unless the_return.due_on && the_return.to_pay_cents.positive?

      days = (the_return.due_on - today).to_i
      kind = if days.zero? then "sales_tax_return_due_today"
      elsif days.positive? && days <= schedule.reminder_days_before then "sales_tax_return_due_soon"
      end
      return unless kind

      sent = schedule.with_lock do
        next false if schedule.reminded?(the_return.period_start, kind)

        schedule.note_reminder!(the_return.period_start, kind, on: today)
        true
      end
      recipients(schedule.organization).each { |user| deliver(user, schedule, the_return, kind) } if sent
    end

    # Who can open the Sales tax page: the owner and the managers.
    def recipients(organization)
      ids = organization.organization_roles.where(company_role: "manager").pluck(:user_id) + [ organization.owner_id ]
      User.where(id: ids.compact.uniq).select { |user| organization.manageable_by?(user) }
    end

    def deliver(user, schedule, the_return, kind)
      organization = schedule.organization
      path = path_for(the_return)
      Notifier.deliver(user: user, category: "ticketing_money", kind: kind, template_key: kind, path: path,
                       organization: organization, subject: schedule,
                       variables: { organization_name: organization.name, tax_name: the_return.tax_name, period: the_return.period_label,
                                    due_date: the_return.due_on.strftime("%A, %B %-d"), agency_name: schedule.agency_name,
                                    amount: ActiveSupport::NumberHelper.number_to_currency(the_return.to_pay_cents / 100.0), return_url: path })
    rescue StandardError => e
      # One person's notice failing never stops the others'.
      Rails.logger.error("[SalesTaxReturnNotices] schedule #{schedule.id} #{kind} to user #{user.id}: #{e.class}: #{e.message}")
      nil
    end
  end
end
