# frozen_string_literal: true

# Access by module, for views (OrganizationAccess): whether the current
# person can see a module, and whether they can change it.
module OrganizationAccessHelper
  def module_access?(module_key, level = :view)
    OrganizationAccess.allows?(Current.user, Current.organization, module_key, level)
  end

  def module_change?(module_key)
    module_access?(module_key, :manage)
  end

  # True on a page of a section that this person's role gives them to
  # manage. False for owners and managers (their own checks say yes) and
  # on a page that belongs to no section.
  def role_manages_this_section?
    return false unless Current.user && Current.organization && respond_to?(:controller_path)

    OrganizationAccess.role_level_for_controller(Current.user, Current.organization, controller_path) == "manage"
  end
end
