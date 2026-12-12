# frozen_string_literal: true

# The contractor's side hears when the organization moves, cancels, removes,
# or brings back a date on a signed contract (Tim, 2026-12-11: "Yes, add
# it"). Until then nobody on that side heard, unless they had requested the
# change themselves (ContractDateRequestNotices.done).
#
# Show's own callbacks record each change (record), so every way a date
# changes is covered: Shows & Events, a series, the contract page's dates,
# Cancel or move this date, and a signed amendment. The changes of one
# request share ShowChanges' batch, and a job sent a minute later
# (ContractDateNoticesJob) gives each contract one notification for all of
# them, so moving ten dates is one notice, not ten.
#
# Who: the contractor's own person (the one who signs) and the contract
# people they brought, each with a CocoScout login. A notification only,
# never an email (fewer emails). Somebody without a login hears nothing from
# here; the organization is still the one to reach them.
#
# Never told: a change they made themselves (a signed amendment applied as
# they sign), a change that answers their own request (they get "done, as
# you requested" instead), a date in the past, a contract that isn't signed
# and running (a draft's dates are still being worked out; an ended or
# canceled contract has nothing left to change), and a date moved and moved
# back within the batch.
class ContractDateNotices
  KEY = "contract_dates_changed"
  # The notification's line names every change up to this many; past it, it
  # says how many dates changed, and its own page lists them all.
  NAMED_IN_LINE = 3

  TEMPLATES = [
    { key: KEY, name: "Contract dates changed by the organization (to the contractor)",
      subject: "{{organization_name}} {{headline_words}}",
      body: %(<p>{{organization_name}} changed {{dates_words}} on the contract for {{production_name}}:</p><ul>{{changes_list}}</ul><p><a href="{{contract_url}}">Open the contract</a></p>),
      variables: [
        { "name" => "organization_name", "description" => "The organization the contract is with" },
        { "name" => "production_name", "description" => "The production the contract is for" },
        { "name" => "headline_words", "description" => "What changed, e.g. moved Fri Dec 18 at 8:00 PM to 9:00 PM, on the contract for Improv Night" },
        { "name" => "dates_words", "description" => "this date, or these dates" },
        { "name" => "changes_list", "description" => "Each change, one list item apiece" },
        { "name" => "contract_url", "description" => "The contract's page" }
      ] }
  ].freeze

  class << self
    def ensure!(keys: nil, overwrite: false)
      TEMPLATES.each do |spec|
        next if keys && !keys.include?(spec[:key])

        template = ContentTemplate.find_or_initialize_by(key: spec[:key])
        next if template.persisted? && !overwrite

        template.assign_attributes(name: spec[:name], category: "contracts", channel: "message", template_type: "structured",
                                   active: true, subject: spec[:subject], body: spec[:body], available_variables: spec[:variables])
        template.save!
      end
    end

    # --- Recording (from Show's callbacks) ---------------------------------

    # kind: moved (was_starts_at is where it was), canceled, removed (before
    # the show goes), or restored (brought back from canceled).
    def record(show, kind:, was_starts_at: nil)
      contract = show.space_rental&.contract
      return unless contract&.status_active?

      batch = ShowChanges.batch
      existing = ContractDateNotice.pending.find_by(batch: batch, show_id: show.id)
      return merge!(existing, show, kind) if existing

      # A canceled date taken away, or moved: it was already off.
      return if show.canceled? && kind.in?(%w[removed moved])

      was = was_starts_at || show.date_and_time
      now = kind.in?(%w[moved restored]) ? show.date_and_time : nil
      return if [ was, now ].compact.max < Time.current

      notice = ContractDateNotice.create!(organization: contract.organization, contract: contract, show: show,
                                          changed_by_user: Current.user, batch: batch, kind: kind,
                                          was_starts_at: was, now_starts_at: now)
      # One job a batch: the first change in it sends for all of them.
      ContractDateNoticesJob.set(wait: 1.minute).perform_later(batch) unless ContractDateNotice.pending.where(batch: batch).where.not(id: notice.id).exists?
      notice
    rescue StandardError => e
      # A notice that can't be recorded never undoes or fails the change.
      Rails.logger.error("[ContractDateNotices] show #{show.id} #{kind}: #{e.class}: #{e.message}")
      nil
    end

    # --- Sending (ContractDateNoticesJob) ----------------------------------

    def deliver_batch(batch)
      ContractDateNotice.transaction do
        # A second job for the same batch finds these taken and sends nothing.
        pending = ContractDateNotice.pending.where(batch: batch).lock("FOR UPDATE SKIP LOCKED").order(:was_starts_at, :id).to_a
        pending.group_by(&:contract_id).each do |contract_id, notices|
          contract = Contract.find_by(id: contract_id)
          deliver(contract, notices) if contract&.status_active?
        end
        ContractDateNotice.where(id: pending.map(&:id)).update_all(notified_at: Time.current)
      end
    end

    # The daily pass: a batch still waiting long after its job should have
    # run is sent.
    def sweep!(now: Time.current)
      ContractDateNotice.pending.where(created_at: ...(now - 10.minutes)).distinct.pluck(:batch).each { |batch| deliver_batch(batch) }
    end

    def deliver(contract, notices)
      answered = answered_by_request(contract, notices)
      path = routes.my_contract_path(contract)
      recipients(contract).each do |user|
        theirs = notices.reject { |n| n.changed_by_user_id == user.id || answered[n.id]&.include?(user.id) }
        next if theirs.empty?

        send_to(user, contract, theirs, path)
      end
    end

    # The people on the contractor's side with a login: the contractor's own
    # person and the contract people.
    def recipients(contract)
      [ contract.contractor&.person, *contract.people ].compact.filter_map(&:user).uniq
    end

    # The words for these changes, in the organization's time zone.
    def words(contract, notices)
      zone = contract.organization.time_zone.presence || Time.zone.name
      changes = notices.map { |n| change_words(n, zone) }
      production = contract.production&.name || contract.production_name.to_s
      headline = if changes.size <= NAMED_IN_LINE
        "#{join(changes)}, on the contract for #{production}"
      else
        "changed #{changes.size} dates on the contract for #{production}"
      end
      { organization_name: contract.organization.name, production_name: production, headline_words: headline,
        dates_words: changes.size == 1 ? "this date" : "these dates",
        changes_list: changes.map { |c| "<li>#{ERB::Util.html_escape(c.upcase_first)}</li>" }.join }
    end

    def change_words(notice, zone)
      was = notice.was_starts_at.in_time_zone(zone)
      now = notice.now_starts_at&.in_time_zone(zone)
      case notice.kind
      when "moved" then "moved #{moment(was)} to #{target(was, now)}"
      when "canceled" then "canceled #{moment(was)}"
      when "removed" then "removed #{moment(was)}"
      when "restored"
        now && now != was ? "brought back #{moment(was)}, now #{target(was, now)}" : "brought back #{moment(now || was)}"
      end
    end

    private

    # A second change to a date already waiting in this batch: from where it
    # was to where it ended up, or nothing if it ended where it started.
    def merge!(notice, show, kind)
      case kind
      when "moved"
        return notice if notice.kind.in?(%w[canceled removed])

        if notice.kind == "moved" && show.date_and_time == notice.was_starts_at
          notice.destroy!
        else
          notice.update!(now_starts_at: show.date_and_time)
        end
      when "canceled", "removed"
        # Brought back and off again in one go: as it was before.
        return notice.destroy! if notice.kind == "restored"

        notice.update!(kind: kind, now_starts_at: nil) unless notice.kind == "removed"
      when "restored"
        # Canceled and brought back in one go: nothing changed, unless it
        # had moved before it was canceled.
        if notice.kind == "canceled"
          notice.destroy!
          record(show, kind: "moved", was_starts_at: notice.was_starts_at) if show.date_and_time != notice.was_starts_at
        end
      end
      notice
    end

    # The requests this batch answered: each change with the users whose own
    # request it was. They are notified "done, as you requested" already.
    def answered_by_request(contract, notices)
      since = notices.map(&:created_at).min - 5.minutes
      done = contract.date_requests.where(status: "done").where(closed_at: since..).to_a
      notices.each_with_object({}) do |notice, map|
        askers = done.select { |request| answers?(request, notice) }.map(&:requested_by_id)
        map[notice.id] = askers.to_set if askers.any?
      end
    end

    def answers?(request, notice)
      return false unless request.original_at && request.original_at.to_i == notice.was_starts_at.to_i
      return false if request.show_id && notice.show_id && request.show_id != notice.show_id

      case request.kind
      when "move" then notice.kind == "moved" && request.proposed_at&.to_i == notice.now_starts_at&.to_i
      when "cancel" then notice.kind.in?(%w[canceled removed])
      else false
      end
    end

    def send_to(user, contract, notices, path)
      variables = words(contract, notices).merge(contract_url: path).transform_keys(&:to_s)
      Notifier.deliver_rendered(user: user, category: "contracts", kind: KEY,
                                subject: ContentTemplateService.render_subject(KEY, variables),
                                body: ContentTemplateService.render_body(KEY, variables),
                                organization: contract.organization)
    rescue StandardError => e
      Rails.logger.error("[ContractDateNotices] contract #{contract.id} user #{user.id}: #{e.class}: #{e.message}")
      nil
    end

    # "Fri Dec 18 at 8:00 PM". Never a comma inside, so a list of them reads.
    def moment(time) = "#{time.strftime('%a %b %-d')} at #{time.strftime('%-l:%M %p')}"

    # The same day reads as a time alone; another day needs both.
    def target(was, now) = was.to_date == now.to_date ? now.strftime("%-l:%M %p") : moment(now)

    def join(list) = list.to_sentence(words_connector: ", ", two_words_connector: " and ", last_word_connector: ", and ")

    def routes = Rails.application.routes.url_helpers
  end
end
