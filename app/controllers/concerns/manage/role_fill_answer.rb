# frozen_string_literal: true

module Manage
  # "Who can fill it?", as a role's window sends it (manage/roles/_fill):
  # fill, does[] (names from the organization's list), and person_ids[].
  module RoleFillAnswer
    private

    def answer_fill(role)
      return role.set_fill(RoleFill::ANYONE) if role.break?
      return unless params.key?(:fill)

      given = Array(params[:person_ids]).map(&:to_i)
      # Someone already on the list can stay on it after leaving Contacts.
      people = Current.organization.people.where(id: given).ids | (given & role.fill_person_ids)
      labels = params[:fill] == RoleFill::DOES ? CastingLabel.named(Current.organization, CastingLabel::DOES, params[:does]).ids : []
      role.set_fill(params[:fill], label_ids: labels, person_ids: people)
    end
  end
end
