# frozen_string_literal: true

module Sales
  # From a lead to its organization on CocoScout. Someone who signs up
  # through the lead's own link, or with an address we wrote to, is matched
  # by itself: the lead is linked, its free months start, and its rep is
  # set. Anything less certain is asked: "Is this your lead?"
  module Linker
    module_function

    # The lead's link was pressed and this person signed in or signed up.
    def claim!(token, user)
      lead = token.present? && Lead.find_by(token: token.to_s)
      return if !lead || lead.organization_id || user.superadmin?

      lead.update!(signed_up_user: user)
      # They had an organization before any of this: not a signup, so a
      # person looks.
      Organization.where(owner: user).find_each { |organization| ask!(lead, organization, "Its owner pressed this lead's link.") }
    rescue StandardError => e
      raise if Rails.env.test?

      Rails.logger.error("[Sales::Linker] claim: #{e.class}: #{e.message}")
    end

    # Organization#after_create_commit. Never in the way of making one.
    def organization_created(organization)
      return unless Lead.exists?

      lead = lead_of(organization)
      return ask!(lead, organization, "It was made to sign a contract, by an address of this lead's.") if lead && organization.made_for_contractor_at
      return link!(lead, organization, starts_on: organization.created_at.to_date) if lead

      LeadMatchJob.perform_later(organization.id)
    rescue StandardError => e
      raise if Rails.env.test?

      Rails.logger.error("[Sales::Linker] organization #{organization.id}: #{e.class}: #{e.message}")
    end

    def lead_of(organization)
      owner = organization.owner
      open = Lead.where(organization_id: nil)
      open.where(signed_up_user_id: owner.id).first || open.joins(:lead_contacts).where(lead_contacts: { email: owner.email_address.to_s.downcase }).first
    end

    # Looks like a lead: its website's domain, or its name.
    def look_for_a_match!(organization)
      return if organization.sales_assignments.exists?

      domain = Lead.own_domain(organization.owner.email_address)
      Lead.where(organization_id: nil).includes(:lead_contacts).find_each do |lead|
        if domain && [ lead.website, *lead.lead_contacts.map(&:email) ].any? { |one| Lead.own_domain(one) == domain }
          ask!(lead, organization, "Its owner's address has the same domain as this lead.")
        elsif lead.name.casecmp?(organization.name)
          ask!(lead, organization, "It has the same name as this lead.")
        end
      end
    end

    def ask!(lead, organization, reason)
      LeadMatch.create_or_find_by!(lead: lead, organization: organization) { |match| match.reason = reason }
    end

    # months: what a person chose on the window (0 for none); nil goes by
    # the offer.
    def link!(lead, organization, rep: nil, by: nil, starts_on: Date.current, months: nil)
      rep ||= lead.sales_rep || SalesRep.current.first
      Lead.transaction do
        lead.update!(organization: organization, signed_up_at: lead.signed_up_at || organization.created_at)
        lead.note!("link", "Linked to #{organization.name} on CocoScout.", by: by)
        lead.move_to!("signed_up", by: by, because: "Signed up.") unless lead.stage == "selling"
        LeadMatch.where(organization: organization).or(LeadMatch.where(lead: lead)).waiting.find_each { |match| match.answer!(match.lead_id == lead.id && match.organization_id == organization.id) }
        Offer.start!(lead, organization, months: months, by: by) unless months == 0
        if rep && SalesAssignment.now_for(organization).nil?
          SalesAssignment.give!(organization, rep, starts_on: starts_on, lead: lead, by: by)
          lead.note!("rep", "#{rep.name} is the sales rep.", by: by)
        end
      end
    end

    # The first sale: the same moment year one begins.
    def first_sale!(organization)
      Lead.where(organization: organization, stage: "signed_up").find_each { |lead| lead.move_to!("selling", because: "Made its first sale.") }
    end
  end
end
