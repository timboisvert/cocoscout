# frozen_string_literal: true

module Sales
  # An email's finished words for one lead: the text with everything filled
  # in, the rep's name, and the footer. What couldn't be filled in is in
  # #problems, and an email with a problem waits for a person.
  class Composer
    attr_reader :lead, :rep, :contact

    # A made-up lead, to see a text with everything filled in.
    def self.sample(rep, program: nil)
      lead = Lead.new(name: "The Lantern Room", token: "preview", sales_program: program, nonprofit: program&.key == "community",
                      sentence: "Your Friday open mic has run every week since 2019, which is hard to do.")
      new(lead, rep || SalesRep.new(name: "Your name"), contact: LeadContact.new(name: "Priya Nair", email: "hello@lanternroom.example"),
                                                        also: { "free_until" => Offer.current.months.months.from_now.strftime("%B %-d") })
    end

    def initialize(lead, rep, contact: nil, sentence: nil, also: {})
      @also = also
      @lead = lead
      @rep = rep
      @contact = contact || lead.main_contact
      @sentence = sentence.presence || lead.sentence
    end

    def program_email(step)
      template = Texts.for_step(lead.sales_program, step)
      Written.new(subject: first_subject(step, template), body: Words.join(fill(template.body), signature), problems: problems(template, step))
    end

    # A starting text for a reply. The person changes it before it goes.
    def reply(template) = Words.join(fill(template.body), rep.first_name)

    def signature = "#{rep.name}\nCocoScout"
    # Nothing goes out without our address; until it's entered, a preview
    # shows where it goes.
    def footer = fill(Texts.footer.body, "mailing_address" => Settings.mailing_address || "(our mailing address)")

    # In rich text, what is filled in is words, never markup.
    def fill(text, also = {})
      rich = Words.rich?(text)
      ContentTemplate.interpolate(text, values.merge(also).transform_values { |value| rich ? ERB::Util.html_escape(value.to_s).to_str : value || "" })
    end

    def values
      offer = Offer.for(lead)
      @values ||= {
        "organization" => lead.name, "first_name" => contact&.first_name, "sentence" => @sentence, "pictures_link" => Settings.url("/ticketing"),
        "signup_link" => Settings.url("/l/#{lead.token}"), "free_months" => Offer.words(offer.months_for(lead)), "everyone_months" => Offer.words(offer.months),
        "nonprofit_months" => Offer.words(offer.nonprofit_months), "year_months" => (12 + offer.months_for(lead)).to_s, "offer_ends" => offer.ends_on.strftime("%B %-d"),
        "free_until" => lead.organization&.comped_until&.strftime("%B %-d"), "mailing_address" => Settings.mailing_address,
        "unsubscribe_link" => Settings.url("/u/#{Unsubscribe.token(contact&.email)}")
      }.merge(@also)
    end

    OFFER_FILL_INS = %w[free_months everyone_months nonprofit_months year_months offer_ends].freeze

    def names_offer?(template) = (used(template) & OFFER_FILL_INS).any?

    private

    def used(template) = template.variable_names

    def problems(template, step)
      list = []
      list << "Write one true sentence about them." if step == 1 && @sentence.blank?
      list << "The offer has ended, and this text names it." if names_offer?(template) && !Offer.for(lead).open?
      blank = used(template).reject { |name| name == "sentence" || values[name].present? }
      list << "Nothing to fill in for #{blank.map { |name| Texts::FILL_INS.fetch(name, name).downcase }.to_sentence}." if blank.any?
      list << "Write what is still in [brackets]." if template.body.match?(/\[[^\]]+\]/)
      list
    end

    # Follow-ups go out in the first email's thread.
    def first_subject(step, template)
      return fill(template.subject) if step == 1

      sent = lead.sales_emails.program.find_by(step: 1)&.subject
      "Re: #{sent || fill(Texts.for_step(lead.sales_program, 1).subject)}"
    end

    Written = Data.define(:subject, :body, :problems)
  end
end
