# frozen_string_literal: true

module Superadmin
  # A lead and its organization on CocoScout, put together by hand; and an
  # organization's sales rep.
  class SalesLinksController < SalesController
    def create
      lead = Lead.find(params[:id])
      organization = Organization.find_by(id: params[:organization_id])
      return redirect_to(superadmin_sales_lead_path(lead), alert: "Choose an organization.", status: :see_other) if organization.nil?

      link(lead, organization)
      redirect_to superadmin_sales_lead_path(lead), notice: "#{lead.name} is linked to #{organization.name}.", status: :see_other
    end

    # "Is this your lead?"
    def answer
      match = LeadMatch.waiting.find(params[:id])
      if params[:answer] == "yes"
        link(match.lead, match.organization)
        redirect_to superadmin_sales_lead_path(match.lead), notice: "#{match.lead.name} is linked to #{match.organization.name}.", status: :see_other
      else
        match.answer!(false)
        redirect_back_or_to superadmin_sales_path, notice: "#{match.organization.name} is not that lead.", status: :see_other
      end
    end

    def give_rep
      organization = Organization.find(params[:id])
      rep = SalesRep.find(params[:rep])
      starts_on = day_from(params[:starts_on]) || Date.current
      SalesAssignment.give!(organization, rep, starts_on: starts_on, note: params[:note], by: Current.user)
      redirect_to organization_detail_path(organization), notice: "#{rep.name} is the sales rep from #{starts_on.strftime('%B %-d, %Y')}.", status: :see_other
    end

    def end_commission
      organization = Organization.find(params[:id])
      on = day_from(params[:ends_on]) || Date.current
      SalesAssignment.now_for(organization)&.end!(on, note: params[:note])
      redirect_to organization_detail_path(organization), notice: "The last day that earns commission is #{on.strftime('%B %-d, %Y')}.", status: :see_other
    end

    private

    def link(lead, organization)
      ::Sales::Linker.link!(lead, organization, rep: SalesRep.find_by(id: params[:rep]), by: Current.user, starts_on: [ organization.created_at.to_date, lead.created_at.to_date ].max,
                                                months: params[:months].presence&.to_i)
    end
  end
end
