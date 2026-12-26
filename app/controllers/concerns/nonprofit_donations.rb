# frozen_string_literal: true

# The Donations pages only a nonprofit has (1.6): campaigns, recording a
# donation by hand, and year-end letters. An organization that answered No
# sees none of them (NonprofitStatus is the one reader of the answer).
module NonprofitDonations
  extend ActiveSupport::Concern

  included do
    before_action :require_nonprofit
  end

  private

  # Whether this person's place on the team lets them change donations
  # (OrganizationAccess, the one rule).
  def donations_change?
    OrganizationAccess.allows?(Current.user, Current.organization, :donations, :manage)
  end

  def require_nonprofit
    return if Current.organization.nonprofit_status.nonprofit?

    redirect_to manage_ticket_donations_path, alert: "This is for a nonprofit. Organization settings, under Nonprofit, is where that is answered."
  end

  def require_change!
    return if donations_change?

    redirect_to manage_ticket_donations_path, alert: "You can look at donations but not change them."
  end
end
