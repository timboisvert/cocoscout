# frozen_string_literal: true

# One message to one person listing every date they were just cast in, by
# production (the "casting_table_notification" template). Sent when a
# casting table is finalized and when a whole run's cast is notified.
module CastDatesNotice
  module_function

  # assignments: anything with show and role (cast rows, or a table's choices)
  def send!(person, assignments, organization:)
    return false unless person.user.present? && assignments.any?

    by_production = assignments.group_by { |one| one.show.production }
    rendered = ContentTemplateService.render("casting_table_notification", {
      person_name: person.first_name || "there",
      production_names: by_production.keys.map(&:name).to_sentence,
      shows_by_production: shows_html(by_production)
    })
    MessageService.send_direct(template_key: "casting_table_notification", push_body: rendered[:push_body], sender: nil, recipient_person: person,
                               subject: rendered[:subject], body: rendered[:body], production: by_production.keys.first,
                               organization: organization, system_generated: true)
    true
  end

  # Each date lists what the person was given there, labeled the way the
  # cast page labels it: "Magic (Act 3)" on an act-based date, plain role
  # names otherwise.
  def shows_html(by_production)
    by_production.each_with_object(+"") do |(production, list), html|
      html << "<h3>#{ERB::Util.h(production.name)}</h3>\n<ul>\n"
      list.group_by(&:show).sort_by { |show, _| show.date_and_time }.each do |show, mine|
        roles = ActAssignmentLabeler.labels(mine.map(&:role), show: show).join(", ")
        html << "<li>#{show.date_and_time.strftime('%-m/%-d/%Y %-l %p')} (#{ERB::Util.h(show.display_name)}): #{ERB::Util.h(roles)}</li>\n"
      end
      html << "</ul>\n"
    end
  end
end
