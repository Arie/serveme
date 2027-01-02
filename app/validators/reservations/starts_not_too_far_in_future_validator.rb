# typed: true
# frozen_string_literal: true

module Reservations
  class StartsNotTooFarInFutureValidator < ActiveModel::Validator
    def validate(record)
      return unless record.starts_at && record.starts_at > 3.hours.from_now

      record.errors.add(:starts_at, :too_far_in_future)
    end
  end
end
