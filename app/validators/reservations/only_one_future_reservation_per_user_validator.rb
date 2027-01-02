# typed: true
# frozen_string_literal: true

module Reservations
  class OnlyOneFutureReservationPerUserValidator < ActiveModel::Validator
    def validate(record)
      return unless record.user

      future_reservations = record.user.reservations.future
      record.errors.add(:starts_at, :already_planned) if (future_reservations - [ record ]).any?
    end
  end
end
