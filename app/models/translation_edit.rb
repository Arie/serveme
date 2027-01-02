# typed: true
# frozen_string_literal: true

class TranslationEdit < ActiveRecord::Base
  belongs_to :user

  normalizes :value, with: ->(value) { value.gsub("\r\n", "\n").strip }
  validates :locale, :key, :value, presence: true
end
