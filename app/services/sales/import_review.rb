# frozen_string_literal: true

module Sales
  # What each row of a sheet would become, before anything is saved: a new
  # lead, one already here, already on CocoScout, or left out. Doubles,
  # customers, and anyone who unsubscribed are left out every time.
  class ImportReview
    Row = Data.define(:index, :result, :question, :words, :lead, :values) do
      def new? = result == :new
    end
    RESULTS = %i[new already on_cocoscout stopped left_out].freeze
    # A question's answers: [value, button].
    ANSWERS = {
      elsewhere: [ [ "use", "Use it" ], [ "blank", "Leave it blank" ] ],
      same_name: [ [ "two", "Two" ], [ "same", "The same one" ] ]
    }.freeze

    def initialize(import)
      @import = import
    end

    def rows
      @rows ||= begin
        @seen_emails = {}
        @seen_names = {}
        @import.rows.each_with_index.map { |row, index| look_at(index, values_of(row)) }
      end
    end

    def count(result) = rows.count { |row| row.result == result }
    def with(result) = rows.select { |row| row.result == result }
    def questions = rows.select { |row| row.new? && row.question }
    def unanswered = questions.reject { |row| @import.answers.key?(row.index.to_s) }
    # A lead to call: nothing to ask about it.
    def to_call = rows.count { |row| row.new? && row.values["email"].blank? }

    # Saves the new ones and adds what the sheet says to the ones already
    # here. Every lead starts at New, and nobody is written to.
    def add!(by:)
      added = updated = 0
      programs = SalesProgram.all.index_by(&:key)
      LeadImport.transaction do
        raise ActiveRecord::RecordNotSaved, "This sheet was already added." unless @import.lock!.status == "review"

        rows.each do |row|
          case row.result
          when :new then make(row, programs, by) && added += 1
          when :already then update(row, by) && updated += 1
          end
        end
        @import.update!(status: "added", added_at: Time.current, added_count: added, updated_count: updated)
      end
    end

    private

    def values_of(row) = LeadImport::FIELDS.keys.index_with { |field| @import.value(row, field) }

    def look_at(index, values)
      answer = @import.answers[index.to_s]
      email = values["email"].to_s.downcase.presence
      email = nil if email && !email.match?(URI::MailTo::EMAIL_REGEXP)
      unreadable = values["email"].present? && email.nil?
      values = values.merge("email" => (answer == "blank" ? nil : email))
      name = values["name"]
      row = ->(result, words = nil, question: nil, lead: nil) { Row.new(index: index, result: result, question: question, words: words, lead: lead, values: values) }

      return row[:left_out, "No name"] if name.blank?
      return row[:left_out, "Outside the United States"] if abroad?(values)
      return row[:stopped, "Unsubscribed or bounced"] if email && stopped.include?(email)
      return row[:on_cocoscout, on_cocoscout(email, values)] if on_cocoscout(email, values)

      key = [ name.downcase, values["city"].to_s.downcase ]
      lead = leads_by_email[email] || leads_by_name[key] || leads_by_domain[Lead.own_domain(values["website"])]
      return row[:already, "Already a lead", lead: lead] if lead
      return row[:left_out, "In this sheet twice"] if (email && @seen_emails[email]) || @seen_names[key]

      same_name = leads_named[name.downcase]
      return row[:already, "Already a lead", lead: same_name] if same_name && answer == "same"

      @seen_emails[email] = @seen_names[key] = true
      @seen_emails.delete(nil)
      if same_name then row[:new, "Same name as a lead in #{same_name.city_and_state.presence || 'another city'}. Are they two organizations?", question: :same_name]
      elsif unreadable then row[:new, "Its address couldn't be read, so it will be a lead to call."]
      elsif email.nil? then row[:new, "No email. It will be a lead to call."]
      elsif (page = found_elsewhere(values)) then row[:new, "The address was found at #{page}, not on their own website.", question: :elsewhere]
      else row[:new]
      end
    end

    def abroad?(values)
      country = values["country"].to_s.downcase.delete(".")
      return country.exclude?("united states") && !country.in?(%w[us usa america]) if country.present?

      values["state"].present? && UsStates.code(values["state"]).nil?
    end

    def found_elsewhere(values)
      page = Lead.domain_of(values["email_found_at"])
      return nil if page.nil?

      own = [ values["website"], values["email"] ].filter_map { |text| Lead.domain_of(text) }
      page unless own.any? { |one| page == one || page.end_with?(".#{one}") || one.end_with?(".#{page}") }
    end

    def on_cocoscout(email, values)
      return "#{team_emails[email]} is already on CocoScout" if email && team_emails[email]

      domain = Lead.own_domain(email) || Lead.own_domain(values["website"])
      return "#{team_domains[domain]} is already on CocoScout" if domain && team_domains[domain]

      organizations["#{values['name'].downcase}|#{values['city'].to_s.downcase}"]&.then { |name| "#{name} is already on CocoScout" }
    end

    # ---- what is already here ----

    def stopped = @stopped ||= (SalesStop.pluck(:email) + EmailSuppression.pluck(:email)).to_set
    def all_leads = @all_leads ||= Lead.includes(:main_contact).to_a
    def leads_by_name = @leads_by_name ||= all_leads.index_by { |lead| [ lead.name.downcase, lead.city.to_s.downcase ] }
    def leads_named = @leads_named ||= all_leads.index_by { |lead| lead.name.downcase }
    def leads_by_domain = @leads_by_domain ||= all_leads.index_by { |lead| Lead.own_domain(lead.website) }.except(nil)

    def leads_by_email
      @leads_by_email ||= LeadContact.where.not(email: nil).includes(:lead).to_h { |contact| [ contact.email, contact.lead ] }
    end

    # Owners and everyone on a team: { email => organization }.
    def team_emails
      @team_emails ||= (Organization.joins(:owner).pluck("users.email_address", :name) +
                        OrganizationRole.joins(:user, :organization).pluck("users.email_address", "organizations.name")).to_h { |email, name| [ email.to_s.downcase, name ] }
    end

    def team_domains = @team_domains ||= team_emails.to_h { |email, name| [ Lead.own_domain(email), name ] }.except(nil, "cocoscout.com")

    def organizations
      @organizations ||= Organization.left_joins(:locations).pluck(:name, "locations.city").to_h { |name, city| [ "#{name.downcase}|#{city.to_s.downcase}", name ] }
    end

    # ---- saving ----

    def make(row, programs, by)
      values = row.values
      key = Groups.guess(kind: values["kind"], name: values["name"], email: values["email"], notes: values["notes"])
      lead = @import.leads.create!(
        **values.slice("name", "city", "state", "kind", "website", "ticketing_site", "notes", "email_found_at").symbolize_keys,
        source: @import.source, sales_program: programs[key], nonprofit: Groups.nonprofit?(key, "#{values['kind']} #{values['notes']}")
      )
      if values.values_at("email", "contact_name", "phone").any?
        lead.lead_contacts.create!(name: values["contact_name"], title: values["contact_title"], email: values["email"], phone: values["phone"], main: true)
      end
      lead.note!("import", "Added from #{@import.filename}.", by: by)
    end

    # What the sheet knows and the lead doesn't; what someone wrote stays.
    def update(row, by)
      lead = row.lead
      values = row.values
      blank = values.slice("city", "state", "kind", "website", "ticketing_site").reject { |field, value| value.blank? || lead[field].present? }
      notes = [ lead.notes, values["notes"] ].compact_blank.uniq.join("\n\n") if values["notes"].present? && lead.notes.to_s.exclude?(values["notes"])
      lead.update!(**blank.symbolize_keys, **(notes ? { notes: notes } : {}))
      contact = lead.main_contact || lead.lead_contacts.new(main: true)
      contact.update!(name: contact.name || values["contact_name"], title: contact.title || values["contact_title"],
                      phone: contact.phone || values["phone"], email: contact.email || values["email"])
      lead.note!("import", "On another sheet, #{@import.filename}. What it added is here.", by: by)
    end
  end
end
