# frozen_string_literal: true

module Sales
  # The sales texts: ContentTemplates in "sales", which any rep changes in
  # Sales, Emails, Texts. Changing one changes every email not yet sent,
  # except a first email someone has approved. How it read before is kept.
  #
  # Fill-ins are {{organization}} and the like. Anything in [brackets] is for
  # the person to write before it goes.
  module Texts
    CATEGORY = "sales"
    FOOTER_KEY = "sales_footer"
    REPLY_PREFIX = "sales_reply_"
    FILL_INS = {
      "organization" => "Organization", "first_name" => "First name", "sentence" => "The sentence about them", "pictures_link" => "Pictures link",
      "signup_link" => "Their sign-up link", "free_months" => "Free months", "everyone_months" => "Free months, everyone", "nonprofit_months" => "Free months, nonprofits",
      "year_months" => "Months in the first paid year", "offer_ends" => "Last day of the offer", "free_until" => "Day their free months end"
    }.freeze
    FOOTER_FILL_INS = { "mailing_address" => "Mailing address", "unsubscribe_link" => "Unsubscribe link" }.freeze
    class Invalid < StandardError; end

    module_function

    def ensure!
      FirstTexts::NAMES.each_with_index do |(key, (name, starts_on)), position|
        SalesProgram.find_or_create_by!(key: key) { |program| program.assign_attributes(name: name, starts_on: starts_on, position: position) }
        FirstTexts::PROGRAMS.fetch(key).each_with_index { |(title, subject, body), i| add("sales_#{key}_#{i + 1}", title, subject, body) }
      end
      FirstTexts::REPLIES.each { |key, (title, body)| add("#{REPLY_PREFIX}#{key}", title, "Same thread", body) }
      add(FOOTER_KEY, "On every sales email", "Footer", FirstTexts::FOOTER)
    end

    def add(key, name, subject, body)
      ContentTemplate.find_or_create_by!(key: key) do |template|
        template.assign_attributes(name: name, subject: subject, body: body, category: CATEGORY, channel: "email", template_type: "structured", active: true,
                                   available_variables: (key == FOOTER_KEY ? FOOTER_FILL_INS : FILL_INS).map { |fill_in, words| { "name" => fill_in, "description" => words } })
      end
    end

    def all = ContentTemplate.where(category: CATEGORY)
    def footer = all.find_by!(key: FOOTER_KEY)
    def replies = all.where("key LIKE ?", "#{REPLY_PREFIX}%").order(:id)
    def for_step(program, step) = all.find_by!(key: program.text_key(step))
    def footer?(template) = template.key == FOOTER_KEY
    def reply?(template) = template.key.start_with?(REPLY_PREFIX)
    def first_email?(template) = template.key.match?(/\Asales_.+_1\z/) && !reply?(template)
    # Which of our own replies can go; the seeded ones and the programs stay.
    def own?(template) = template.key.start_with?("#{REPLY_PREFIX}own_")

    def add_reply!(name:, body:, by:)
      raise Invalid, "Enter a name for the text." if name.blank?
      raise Invalid, "Enter the text." if Words.blank?(body)

      check_fill_ins!(body, FILL_INS)
      template = add("#{REPLY_PREFIX}own_#{SecureRandom.hex(4)}", name.squish, "Same thread", Words.keep(body))
      SalesTextVersion.create!(content_template: template, subject: template.subject, body: template.body, user: by)
      template
    end

    # Keeps how it read before, then changes it.
    def change!(template, subject: nil, body:, name: nil, by: nil)
      subject = first_email?(template) ? subject.to_s.squish : template.subject
      # The footer stays plain words: the law's two pieces are found in it.
      body = footer?(template) ? Words.text(body).gsub(/\r\n?/, "\n").strip : Words.keep(body)
      check!(template, subject, body)
      return template if subject == template.subject && body == template.body && (name.blank? || name.squish == template.name)

      ContentTemplate.transaction do
        SalesTextVersion.create!(content_template: template, subject: template.subject, body: template.body, user: last_changed_by(template),
                                 created_at: last_version_at(template) || template.created_at)
        template.update!(subject: subject, body: body, name: (own?(template) && name.presence&.squish) || template.name)
        SystemSetting.set("sales_text_by_#{template.id}", { by: by&.id, at: Time.current.iso8601 }.to_json)
      end
      template
    end

    # nil when it is as first written.
    def changed(template)
      saved = SystemSetting.get("sales_text_by_#{template.id}")
      return nil unless saved

      row = JSON.parse(saved)
      { by: User.find_by(id: row["by"]), at: Time.zone.parse(row["at"]) }
    end

    def last_changed_by(template) = changed(template)&.dig(:by)
    def last_version_at(template) = changed(template)&.dig(:at)
    def versions(template) = SalesTextVersion.where(content_template: template).includes(user: :default_person).order(created_at: :desc, id: :desc)

    def check!(template, subject, body)
      raise Invalid, "Enter a subject." if subject.blank?
      raise Invalid, "Enter the text." if Words.blank?(body)

      check_fill_ins!("#{subject} #{body}", footer?(template) ? FOOTER_FILL_INS : FILL_INS)
      if footer?(template)
        missing = FOOTER_FILL_INS.reject { |key, _| body.include?("{{#{key}}}") }.values.map(&:downcase)
        raise Invalid, "The law requires the #{missing.to_sentence} in every sales email. Put #{missing.one? ? 'it' : 'them'} back to save." if missing.any?
      elsif first_email?(template) && body.exclude?("{{sentence}}")
        raise Invalid, "The first email needs the sentence about them. Put {{sentence}} back to save."
      end
    end

    def check_fill_ins!(text, known)
      unknown = text.scan(/\{\{\s*([^}]*?)\s*\}\}/).flatten.uniq - known.keys
      raise Invalid, "There is nothing to fill in for {{#{unknown.first}}}. Choose one from the buttons." if unknown.any?
    end
  end
end
