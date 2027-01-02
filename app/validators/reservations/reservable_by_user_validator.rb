# typed: true
# frozen_string_literal: true

module Reservations
  class ReservableByUserValidator < ActiveModel::Validator
    def validate(record)
      return unless record.server_id.present? && !Server.active.reservable_by_user(record.user).map(&:id).include?(record.server_id)

      record.errors.add(:server_id, :not_available_for_user)
    end
  end
end
