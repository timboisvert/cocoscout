# frozen_string_literal: true

# Requests signatures from people who have just come into a pool, for each
# production that uses it and sends its agreement on its own.
class TalentPoolAgreementsJob < ApplicationJob
  queue_as :default

  def perform(talent_pool_id, person_ids)
    pool = TalentPool.find_by(id: talent_pool_id) or return

    pool.people.where(id: person_ids).find_each do |person|
      AgreementRequestService.auto_send_for_new_member(talent_pool: pool, person: person)
    end
  end
end
