# frozen_string_literal: true

# Emails a month's board packet to everyone with the Board member role.
class BoardPacketJob < ApplicationJob
  queue_as :default

  def perform(organization_id, month, sent_by_id = nil)
    organization = Organization.find_by(id: organization_id) or return
    return unless organization.nonprofit_status.nonprofit?

    sent_by = User.find_by(id: sent_by_id)
    BoardPacket.board(organization).each do |user|
      BoardPacketMailer.packet(organization, Date.parse(month.to_s), user, sent_by).deliver_later
    end
  end
end
