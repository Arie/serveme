# typed: true
# frozen_string_literal: true

module Reservations
  class UserIsAvailableValidator < ActiveModel::Validator
    def validate(record)
      return unless record.collides_with_own_reservation?

      record.errors.add(:starts_at, :overlaps_own_reservation)
      record.errors.add(:ends_at, :overlaps_own_reservation)
    end
  end
end
