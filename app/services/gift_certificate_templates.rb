# frozen_string_literal: true

# The words of the email that carries a gift certificate the organization
# issued (1.7: promotional, in an amount or in tickets), as a seeded
# ContentTemplate. Its front's words, PROMOTIONAL and any expiry date in
# capitals, are a line of their own, as on the printed certificate. A
# certificate that was sold before 1.7 keeps its own template
# (ticket_gift_certificate_issued, TicketingTemplates).
class GiftCertificateTemplates
  ISSUED = "gift_certificate_promotional"

  VARIABLES = [
    { "name" => "first_name", "description" => "The recipient's first name" },
    { "name" => "organization_name", "description" => "The organization that issued it" },
    { "name" => "worth", "description" => "What it's worth, e.g. $10.00 or 2 tickets" },
    { "name" => "code", "description" => "The code, e.g. GIFT-7K3M-Q9XD-N4PW" },
    { "name" => "front", "description" => "What its front says, e.g. PROMOTIONAL · EXPIRES JUNE 30, 2027" },
    { "name" => "good_for", "description" => "The shows it's good for, in words" },
    { "name" => "how_it_works", "description" => "What it does at checkout, for an amount or for tickets" },
    { "name" => "box_office_url", "description" => "The organization's box office page" }
  ].freeze

  TEMPLATES = [
    { key: ISSUED, name: "Gift certificate issued (promotional)",
      subject: "A gift certificate from {{organization_name}}",
      body: %(<p>Hi {{first_name}},</p><p>You have a gift certificate from {{organization_name}}, worth <strong>{{worth}}</strong>. ) +
            %(Its code is <strong style="font-family:monospace;letter-spacing:.05em">{{code}}</strong>.</p>) +
            %(<p style="font-weight:bold;letter-spacing:.04em">{{front}}</p>) +
            %(<p>It's good for {{good_for}}. To use it, choose your tickets at <a href="{{box_office_url}}">{{organization_name}}'s box office</a> ) +
            %(and enter the code on the checkout page, under the total. {{how_it_works}}</p>) }
  ].freeze

  def self.ensure!(keys: nil, overwrite: false)
    TEMPLATES.each do |spec|
      next if keys && !keys.include?(spec[:key])

      template = ContentTemplate.find_or_initialize_by(key: spec[:key])
      next if template.persisted? && !overwrite

      template.assign_attributes(name: spec[:name], category: "ticketing", channel: "email", template_type: "structured",
                                 active: true, subject: spec[:subject], body: spec[:body], available_variables: VARIABLES)
      template.save!
    end
  end
end
