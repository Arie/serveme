# typed: false
# frozen_string_literal: true

require "spec_helper"

describe ApplicationHelper do
  include ActiveSupport::Testing::TimeHelpers

  describe "#festive_season?" do
    it "runs from December 1st through January 7th" do
      { [ 2026, 11, 30 ] => false, [ 2026, 12, 1 ] => true, [ 2027, 1, 7 ] => true, [ 2027, 1, 8 ] => false }.each do |date, festive|
        travel_to(Time.zone.local(*date, 12)) { expect(helper.festive_season?).to be(festive), date.join("-") }
      end
    end
  end

  describe "#new_year_season?" do
    it "runs from December 27th through January 2nd" do
      { [ 2026, 12, 26 ] => false, [ 2026, 12, 27 ] => true, [ 2027, 1, 2 ] => true, [ 2027, 1, 3 ] => false, [ 2027, 1, 27 ] => false }.each do |date, new_year|
        travel_to(Time.zone.local(*date, 12)) { expect(helper.new_year_season?).to be(new_year), date.join("-") }
      end
    end
  end
end
