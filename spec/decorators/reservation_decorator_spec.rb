# typed: false
# frozen_string_literal: true

require 'spec_helper'

describe ReservationDecorator do
  it "shows the location's name as the title of its flag" do
    location = build(:location, name: "Netherlands", flag: "nl")
    reservation = build(:reservation, server: build(:server, location: location))

    expect(described_class.new(reservation).flag).to eq('<span class="flags flags-nl" title="Netherlands"></span>')
  end
end
