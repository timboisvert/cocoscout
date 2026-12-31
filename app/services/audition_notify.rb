# frozen_string_literal: true

# The audition's Notify window (1.5.3, Tim 2026-12-19): everyone with news,
# one ticked line per person in each group, and one message per person.
# Nobody hears anything until the window is sent.
#
#   invitation     put in an in-person session (a message of its own, with
#                  the session, to accept or decline)
#   pools          a decision put them in talent pools
#   cast           a decision cast them in dates
#   not_this_time  a decision said Not this time
#
# A person's decision news comes in one message: a greeting, a paragraph for
# each group they are ticked in, and the organization's name. Each group's
# paragraph is its own template, which the window's Change text rewrites for
# one sending.
class AuditionNotify
  Line = Data.define(:group, :person, :words, :record) do
    # An invitation is one sitting's: someone in two sessions has two lines,
    # each ticked or not on its own.
    def key = group == "invitation" ? "invitation:#{record.id}" : "#{group}:#{person.id}"
  end

  GROUPS = {
    "invitation" => "Invited to a session",
    "pools" => "In a talent pool",
    "cast" => "Cast",
    "not_this_time" => "Not this time"
  }.freeze

  VARIABLES = %w[recipient_name audition_name organization_name talent_pools cast_dates news session_date session_time session_location audition_url]
              .map { |name| { "name" => name, "description" => name.humanize } }.freeze

  TEMPLATES = {
    "audition_decision" => {
      name: "Audition decision (the message around each part)", subject: "[{{audition_name}}] Your audition",
      body: "<p>Hi {{recipient_name}},</p>{{news}}<p>{{organization_name}}</p>",
      push_body: "{{organization_name}} has news about your audition."
    },
    "audition_decision_pools" => {
      name: "Audition decision: in a talent pool", subject: "[{{audition_name}}] You are in a talent pool",
      body: "<p>Thank you for auditioning. You are now in {{talent_pools}}, so we will think of you when we cast our shows.</p>"
    },
    "audition_decision_cast" => {
      name: "Audition decision: cast in a show", subject: "[{{audition_name}}] You are cast",
      body: "<p>You are cast: {{cast_dates}}. Each date is on your CocoScout calendar.</p>"
    },
    "audition_decision_not_this_time" => {
      name: "Audition decision: not this time", subject: "[{{audition_name}}] Your audition",
      body: "<p>Thank you for auditioning. We are not able to offer you a place this time, and we hope you will audition for us again.</p>"
    },
    "audition_session_invitation" => {
      name: "Audition decision: invited to a session", subject: "[{{audition_name}}] You are invited to audition",
      body: "<p>Hi {{recipient_name}},</p><p>You are invited to audition on {{session_date}} at {{session_time}}, at {{session_location}}.</p>" \
            "<p>Please let us know whether you can come: <a href=\"{{audition_url}}\">accept or decline</a>.</p><p>{{organization_name}}</p>",
      push_body: "You are invited to audition on {{session_date}} at {{session_time}}."
    },
    # Not Notify's: the one message a performer gets with nobody sending it,
    # when their audition request arrives (AuditionRequestNotificationJob).
    "audition_request_received" => {
      name: "Audition request received (to the performer)", subject: "[{{audition_name}}] Your audition request arrived",
      body: "<p>Hi {{recipient_name}},</p><p>Your audition request for {{audition_name}} arrived. {{organization_name}} will be in touch when there's news.</p>" \
            "<p><a href=\"{{audition_url}}\">See your auditions</a></p>",
      push_body: "Your audition request for {{audition_name}} arrived."
    }
  }.freeze

  GROUP_TEMPLATE = {
    "invitation" => "audition_session_invitation", "pools" => "audition_decision_pools",
    "cast" => "audition_decision_cast", "not_this_time" => "audition_decision_not_this_time"
  }.freeze

  def self.ensure!(overwrite: false)
    TEMPLATES.each do |key, words|
      template = ContentTemplate.find_or_initialize_by(key: key)
      next if template.persisted? && !overwrite

      template.assign_attributes(name: words[:name], category: "casting", channel: "both", subject: words[:subject], body: words[:body],
                                 template_type: "structured", active: true, available_variables: VARIABLES)
      template.push_body = words[:push_body] if words[:push_body] && template.has_attribute?(:push_body)
      template.save!
    end
  end

  # A group's paragraph as plain text, for the window's Change text.
  # The invitation's greeting, its accept or decline link, and the
  # organization's name are not part of the words changed: they are put
  # back around them, so a changed invitation still has its link.
  def self.text_for(group)
    body = ContentTemplate.active.find_by(key: GROUP_TEMPLATE.fetch(group))&.body.to_s
    paragraphs = body.scan(%r{<p>(.*?)</p>}m).flatten
    paragraphs = [ body ] if paragraphs.empty?
    paragraphs = paragraphs.reject { |para| para.include?("{{recipient_name}}") || para.include?("{{audition_url}}") || para.strip == "{{organization_name}}" } if group == "invitation"
    paragraphs.map { |para| para.gsub(/<[^>]+>/, "").strip }.reject(&:blank?).join("\n\n")
  end

  def initialize(audition)
    @audition = audition
  end

  def lines
    @lines ||= invitation_lines + decision_lines
  end

  def by_group = lines.group_by(&:group)
  def people_count = lines.map { |line| line.person.id }.uniq.size
  def any? = lines.any?

  # The ticked lines (their keys) are sent. texts: { group => changed words }.
  # Returns how many people were notified.
  def deliver!(keys, sender:, texts: {})
    wanted = lines.select { |line| Array(keys).include?(line.key) }
    told = []
    wanted.select { |line| line.group == "invitation" }.each do |line|
      told << line.person if invite!(line, sender, texts["invitation"])
    end
    wanted.reject { |line| line.group == "invitation" }.group_by(&:person).each do |person, theirs|
      told << person if decide!(person, theirs, sender, texts)
    end
    told.uniq.size
  end

  private

  def invitation_lines
    return [] unless @audition.has_sessions?

    Audition.joins(:audition_request, :audition_session)
            .where(audition_requests: { audition_cycle_id: @audition.id, archived_at: nil }, invited_at: nil, auditionable_type: "Person")
            .where("audition_sessions.start_at > ?", Time.current)
            .includes(:auditionable, audition_session: :location).order("audition_sessions.start_at")
            .map { |sitting| Line.new(group: "invitation", person: sitting.auditionable, words: session_words(sitting.audition_session), record: sitting) }
  end

  def decision_lines
    @audition.audition_decisions.to_notify.includes(:person, audition_decision_pools: :talent_pool, audition_decision_casts: %i[show role])
             .order(:created_at).flat_map do |decision|
      if decision.not_this_time?
        [ Line.new(group: "not_this_time", person: decision.person, words: nil, record: decision) ]
      else
        found = []
        pools = pools_to_tell(decision).map { |row| row.talent_pool.display_name }
        found << Line.new(group: "pools", person: decision.person, words: pools.to_sentence, record: decision) if pools.any?
        found << Line.new(group: "cast", person: decision.person, words: cast_words(decision), record: decision) if casts_to_tell(decision).any?
        found
      end
    end
  end

  # The pools and parts whose news is still to send, and still true: a pool
  # they were since taken out of, or a part they were since taken off, is
  # never announced.
  def pools_to_tell(decision)
    decision.audition_decision_pools.select do |row|
      row.notified_at.nil? && (row.talent_pool.fills_itself? || row.talent_pool.talent_pool_memberships.exists?(member: decision.person))
    end
  end

  def casts_to_tell(decision)
    decision.audition_decision_casts.select do |row|
      row.notified_at.nil? &&
        ShowPersonRoleAssignment.exists?(show_id: row.show_id, role_id: row.role_id, assignable_type: "Person", assignable_id: decision.person_id)
    end
  end

  def cast_words(decision)
    casts_to_tell(decision).group_by(&:role).map do |role, rows|
      dates = rows.map(&:show).sort_by(&:date_and_time).map { |show| show.date_and_time.strftime("%A, %B %-d") }
      "#{dates.to_sentence} as #{role.name}"
    end.join("; ")
  end

  def session_words(session)
    [ session.start_at.strftime("%A, %B %-d, %-l:%M %p"), session.location&.name ].compact.join(" · ")
  end

  def base_vars(person)
    { recipient_name: ERB::Util.h(person.first_name.presence || person.name), audition_name: ERB::Util.h(@audition.display_name),
      organization_name: ERB::Util.h(@audition.owner_name) }
  end

  def paragraph(group, vars, texts)
    changed = texts[group].to_s.strip
    if changed.present?
      ContentTemplate.interpolate(changed.split(/\n{2,}/).map { |para| "<p>#{ERB::Util.h(para.strip).gsub("\n", '<br>')}</p>" }.join, vars.transform_keys(&:to_s))
    else
      ContentTemplateService.render(GROUP_TEMPLATE.fetch(group), vars)[:body]
    end
  end

  def invite!(line, sender, text)
    sitting = line.record
    session = sitting.audition_session
    vars = base_vars(line.person).merge(
      session_date: session.start_at.strftime("%A, %B %-d"), session_time: session.start_at.strftime("%-l:%M %p"),
      session_location: ERB::Util.h(session.location&.name || "the place in your invitation"),
      audition_url: Rails.application.routes.url_helpers.my_audition_url(sitting, **url_options)
    )
    rendered = ContentTemplateService.render("audition_session_invitation", vars)
    body = rendered[:body]
    if text.to_s.strip.present?
      body = "<p>Hi #{vars[:recipient_name]},</p>#{paragraph('invitation', vars, { 'invitation' => text })}" \
             "<p>Please let us know whether you can come: <a href=\"#{ERB::Util.h(vars[:audition_url])}\">accept or decline</a>.</p><p>#{vars[:organization_name]}</p>"
    end
    sent = send_message(line.person, rendered[:subject], body, rendered[:push_body], sender, "audition_session_invitation", text.present?)
    sitting.update!(invited_at: Time.current) if sent
    sent
  end

  def decide!(person, theirs, sender, texts)
    decision = theirs.first.record
    vars = base_vars(person).merge(
      talent_pools: ERB::Util.h(pools_to_tell(decision).map { |row| row.talent_pool.in_a_sentence }.to_sentence),
      cast_dates: ERB::Util.h(cast_words(decision))
    )
    news = theirs.map { |line| paragraph(line.group, vars, texts) }.join
    rendered = ContentTemplateService.render("audition_decision", vars.merge(news: news))
    sent = send_message(person, rendered[:subject], rendered[:body], rendered[:push_body], sender, "audition_decision", theirs.any? { |line| texts[line.group].present? })
    return false unless sent

    # Only what the ticked lines said is marked sent: a cast line left
    # unticked is still to send, and still shows as not notified on the
    # cast page.
    now = Time.current
    groups = theirs.map(&:group)
    pools_to_tell(decision).each { |row| row.update!(notified_at: now) } if groups.include?("pools")
    if groups.include?("cast")
      casts_to_tell(decision).each do |cast|
        cast.update!(notified_at: now)
        note = ShowCastNotification.find_or_initialize_by(show_id: cast.show_id, assignable_type: "Person", assignable_id: person.id, role_id: cast.role_id)
        note.update!(notification_type: :cast, notified_at: now)
      end
    end
    decision.reload
    decision.update!(notified_at: now) if decision.not_this_time? || (pools_to_tell(decision).empty? && casts_to_tell(decision).empty?)
    true
  end

  def send_message(person, subject, body, push_body, sender, template_key, custom)
    return false if person.email.blank? || person.user.nil?

    # The names were escaped for the message's HTML; a subject is plain text.
    subject = CGI.unescapeHTML(subject.to_s)

    MessageService.send_direct(sender: sender, recipient_person: person, subject: subject, body: body, template_key: template_key,
                               push_body: push_body, production: @audition.production, organization: @audition.organization,
                               system_generated: true, custom_words: custom).present?
  end

  def url_options
    Rails.application.config.action_mailer.default_url_options || { host: "localhost", port: 3000 }
  end
end
