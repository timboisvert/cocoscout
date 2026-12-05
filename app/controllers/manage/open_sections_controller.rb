# frozen_string_literal: true

module Manage
  # The way into a section's full version, on Pro (OpenSections): a section
  # shows by use, so an organization that hasn't used Staffing sees what it
  # is and "Start using Staffing", and pressing it opens the whole section
  # from then on (Tim, 2026-12-04: "She should have to say I want to start
  # staffing"). Outside the Pro modules on purpose, so the gate doesn't
  # stand in front of its own way in. For owners and managers.
  class OpenSectionsController < Manage::ManageController
    before_action :ensure_org_owner_or_manager

    # POST /manage/sections/:feature/start
    def start
      feature = params[:feature].to_s.to_sym
      return redirect_to(manage_path) unless OpenSections::SECTIONS.include?(feature)

      # Off Pro nothing starts: the section's page says what Pro adds.
      OpenSections.start!(Current.organization, feature)
      redirect_to OpenSections.front_path(feature)
    end
  end
end
