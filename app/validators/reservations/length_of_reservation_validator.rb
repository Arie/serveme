# typed: true
# frozen_string_literal: true

module Reservations
  class LengthOfReservationValidator < ActiveModel::Validator
    def validate(record)
      return unless !record.extending && record.duration.round > maximum_reservation_length(record)

      duration_in_hours = (maximum_reservation_length(record) / 3600.0).round

      record.errors.add(:ends_at, :maximum_duration, count: duration_in_hours)
    end

    private

    def maximum_reservation_length(record)
      record.user.maximum_reservation_length
    end
  end
end
