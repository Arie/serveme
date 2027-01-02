# typed: true
# frozen_string_literal: true

module Reservations
  class StartsNotTooFarInPastValidator < ActiveModel::Validator
    def validate(record)
      return unless record.starts_at && record.starts_at < 15.minutes.ago

      record.errors.add(:starts_at, :too_far_in_past)
    end
  end
end
