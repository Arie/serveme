# typed: true
# frozen_string_literal: true

module Reservations
  class MapIsValidValidator < ActiveModel::Validator
    def validate(record)
      return if record.first_map.blank?

      record.errors.add(:first_map, :unsupported_mode) if record.first_map.starts_with?(MapUpload.invalid_types_regex)
      record.errors.add(:first_map, :unknown_map) unless MapUpload.available_maps.include?(record.first_map)
    end
  end
end
