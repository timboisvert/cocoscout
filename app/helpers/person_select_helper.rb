# frozen_string_literal: true

# The person selector (shared/person_select): what its field and sheet know
# about a person, the same as Manage::PeoplePickerController#choose sends
# for each row.
module PersonSelectHelper
  PERSON_SELECT_SOURCES = {
    "staff" => "Staff", "pool" => "Talent pool", "contacts" => "All contacts",
    "team" => "Team", "anyone" => "Anyone"
  }.freeze

  # A chosen person for the field: id, name, initials, the words under the
  # name (on staff, the roles they're qualified for), and a headshot.
  def person_select_choice(person, source)
    headshot = person.safe_headshot_variant(:thumb)
    detail =
      if source == "staff"
        member = Current.organization&.organization_staff_members&.includes(:house_roles)&.find_by(person_id: person.id)
        member&.house_roles&.map(&:name)&.sort_by(&:downcase)&.join(", ").presence || "On staff"
      else
        person.email.to_s
      end
    { id: person.id, name: person.name, initials: person.initials, detail: detail,
      headshotUrl: (headshot ? url_for(headshot) : nil) }
  end

  def person_select_placeholder(source)
    case source
    when "staff" then "Search your staff by name or email"
    when "pool" then "Search the talent pool by name or email"
    else "Search by name or email"
    end
  end
end
