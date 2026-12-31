# typed: true
# frozen_string_literal: true

module Reservations
  class PasswordValidator < ActiveModel::Validator
    # Nothing that ends a quoted value or a command in a Source config: ; " / \ or a line break
    FORMAT = /\A[a-zA-Z!@\d\- #$^&*()_+}'|:<>?,.\[\]]*\z/

    def validate(record)
      options[:fields].each do |field|
        value = record.send(field)
        next if value.blank? || value.match?(FORMAT)

        record.errors.add(field, 'Invalid characters, e.g. ;, ", / or \\')
      end
    end
  end
end
