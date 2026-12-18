# frozen_string_literal: true

# The words for several acts at once, each a seeded ContentTemplate:
#
# - SEVERAL: the notice a production team gets when one person gives up
#   several acts in a show at once (VacancyNotificationService
#   .notify_vacancies_created; Tim, 2026-11-24): one notice that names every
#   act, in place of one "vacancy_created" notice per act. Sent the way
#   "vacancy_created" is: a notification, and an email only to someone with
#   no account.
# - INVITE_SEVERAL and INVITE_TOGETHER: the invitation to cover them, one per
#   person for all the open acts (Tim, 2026-12-12). Which one goes follows
#   the production team's choice on the vacancy page: different people may
#   take different acts, or one person takes all of them. Sent the way
#   "vacancy_invitation" is: an email and a notification.
# - FILLED_SEVERAL: the notice when one person claims several of them at
#   once, in place of one "vacancy_filled" notice per act.
class VacancyTemplates
  SEVERAL = "vacancy_created_several"
  INVITE_SEVERAL = "vacancy_invitation_several"
  INVITE_TOGETHER = "vacancy_invitation_together"
  FILLED_SEVERAL = "vacancy_filled_several"
  # A spot any act can take, and a spot for a kind of act other than the one
  # that dropped out
  INVITE_ANY = "vacancy_invitation_any"
  INVITE_KIND = "vacancy_invitation_kind"

  SPOT_VARIABLES = [
    { "name" => "recipient_name", "description" => "The first name of whoever is invited" },
    { "name" => "spot", "description" => "What is wanted, e.g. Juggling or Magic" },
    { "name" => "production_name", "description" => "The production" },
    { "name" => "spot_date", "description" => "The date in full, e.g. Saturday, January 16, at 12:00 PM" },
    { "name" => "show_name", "description" => "The show's name" },
    { "name" => "claim_url", "description" => "The page where they accept" }
  ].freeze

  SPOT_BUTTON = %(<p><a href="{{claim_url}}" style="#{EmailButton::STYLE}">Accept the Spot</a></p><p>Thank you,<br>{{production_name}}</p>).freeze

  INVITE_VARIABLES = [
    { "name" => "recipient_name", "description" => "The first name of whoever is invited" },
    { "name" => "how_many", "description" => "How many, e.g. 2 acts" },
    { "name" => "names", "description" => "Each one by name, e.g. Act 2 · Fan Dance and Act 6 · Tassels" },
    { "name" => "production_name", "description" => "The production" },
    { "name" => "shows_list", "description" => "The show's date and name, one line per linked show" },
    { "name" => "show_date", "description" => "The show's date and time, e.g. December 12 at 8:00 PM" },
    { "name" => "show_name", "description" => "The show's name" },
    { "name" => "claim_url", "description" => "The page where they claim" }
  ].freeze

  TEMPLATES = [
    { key: SEVERAL, name: "Vacancies Created: several acts at once (Producer Notification)",
      description: "Sent to producers when a cast member indicates they can't make several of their acts in one show",
      subject: "{{person_name}} can't make {{how_many}} on {{show_date}}",
      body: %(<p>Hi, {{recipient_name}}</p><p><strong>{{person_name}}</strong> can't make {{how_many}} in <strong>{{production_name}}</strong> on <strong>{{show_date}}</strong>: {{names}}.</p><p>A vacancy has been created for each one, and you can now invite replacements.</p><p><a href="{{show_url}}">Open the show's cast</a></p>),
      variables: [
        { "name" => "recipient_name", "description" => "The first name of whoever gets the notice" },
        { "name" => "person_name", "description" => "Who can't make it" },
        { "name" => "how_many", "description" => "How many, e.g. 2 acts" },
        { "name" => "names", "description" => "Each one by name, e.g. Act 2 · Fan Dance and Act 9 · Finale" },
        { "name" => "production_name", "description" => "The production" },
        { "name" => "show_date", "description" => "The show's date and time, e.g. December 12 at 8:00 PM" },
        { "name" => "show_url", "description" => "The show's cast page" }
      ] },
    { key: INVITE_SEVERAL, name: "Vacancy Invitation: several acts, different people may take them",
      description: "Sent to the people invited to cover several acts one person can't make, when different people may take different acts",
      subject: "Replacement needed for {{how_many}} in {{production_name}}",
      body: %(<p>Hi, {{recipient_name}}</p><p>A replacement is needed for {{how_many}} in {{production_name}}: {{names}}.</p><p>{{shows_list}}</p><p>They can go to different people, so you can claim all of them or only the ones you can do.</p><p>If you're available and interested, click the button below to choose yours.</p><p><a href="{{claim_url}}" style="#{EmailButton::STYLE}">Choose Your Acts</a></p><p>Thank you,<br>{{production_name}}</p>),
      variables: INVITE_VARIABLES },
    { key: INVITE_TOGETHER, name: "Vacancy Invitation: several acts that go to one person",
      description: "Sent to the people invited to cover several acts one person can't make, when one person takes all of them",
      subject: "Replacement needed for {{how_many}} in {{production_name}}",
      body: %(<p>Hi, {{recipient_name}}</p><p>A replacement is needed for {{how_many}} in {{production_name}}: {{names}}.</p><p>{{shows_list}}</p><p>They go to one person, so whoever claims them performs all of them.</p><p>If you're available and interested, click the button below to claim them.</p><p><a href="{{claim_url}}" style="#{EmailButton::STYLE}">Claim the Acts</a></p><p>Thank you,<br>{{production_name}}</p>),
      variables: INVITE_VARIABLES },
    { key: FILLED_SEVERAL, name: "Vacancies Filled: several acts at once (Producer Notification)",
      description: "Sent to producers when one person claims several of the acts someone can't make in one show",
      subject: "{{filled_by_name}} claimed {{how_many}} on {{show_date}}",
      body: %(<p>Hi, {{recipient_name}}</p><p><strong>{{filled_by_name}}</strong> has claimed {{how_many}} that {{person_name}} can't make in <strong>{{production_name}}</strong> on <strong>{{show_date}}</strong>: {{names}}.</p><p><a href="{{show_url}}">Open the show's cast</a></p>),
      variables: [
        { "name" => "recipient_name", "description" => "The first name of whoever gets the notice" },
        { "name" => "filled_by_name", "description" => "Who claimed them" },
        { "name" => "person_name", "description" => "Who can't make them" },
        { "name" => "how_many", "description" => "How many, e.g. 2 acts" },
        { "name" => "names", "description" => "Each one by name, e.g. Act 2 · Fan Dance and Act 6 · Tassels" },
        { "name" => "production_name", "description" => "The production" },
        { "name" => "show_date", "description" => "The show's date and time, e.g. December 12 at 8:00 PM" },
        { "name" => "show_url", "description" => "The show's cast page" }
      ] },
    { key: INVITE_ANY, name: "Role Vacancy Invitation: any act can take the spot",
      description: "Invites someone to take an act's spot with an act of their own. The subject and body are editable before sending.",
      subject: "A spot is open in {{production_name}} on {{spot_date}}",
      body: %(<p>We have a spot for <strong>an act</strong> in {{production_name}} on {{spot_date}}. Bring any act you like. The first person to accept gets it.</p>#{SPOT_BUTTON}),
      variables: SPOT_VARIABLES },
    { key: INVITE_KIND, name: "Role Vacancy Invitation: another kind of act can take the spot",
      description: "Invites someone to take an act's spot with a kind of act the producer named. The subject and body are editable before sending.",
      subject: "A spot is open in {{production_name}} on {{spot_date}}",
      body: %(<p>We have a spot for an act in {{production_name}} on {{spot_date}}. We are looking for <strong>{{spot}}</strong>. The first person to accept gets it.</p>#{SPOT_BUTTON}),
      variables: SPOT_VARIABLES }
  ].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], description: spec[:description], category: "shows", channel: "both",
                                 template_type: "structured", active: true, subject: spec[:subject], body: spec[:body],
                                 available_variables: spec[:variables])
      template.save!
    end
  end
end
