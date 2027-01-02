# typed: true
# frozen_string_literal: true

module Reservations
  class ChronologicalityOfTimesValidator < ActiveModel::Validator
    def validate(record)
      record.errors.add(:ends_at, :minimum_duration) if validatable?(record) && (record.starts_at + 30.minutes) > record.ends_at
    end

    def validatable?(record)
      record.starts_at && record.ends_at
    end
  end
end
