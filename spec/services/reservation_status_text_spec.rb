# typed: false
# frozen_string_literal: true

require "spec_helper"

describe ReservationStatusText do
  it "recognises a fixed status" do
    expect(described_class.match("Ending")).to eq([ :ending, {} ])
  end

  it "extracts the variable part of a status" do
    expect(described_class.match('Server finished loading map "cp_badlands"')).to eq([ :map_loaded, { map: "cp_badlands" } ])
    expect(described_class.match("Creating server (40%)")).to eq([ :creating_progress, { progress: "40" } ])
  end

  it "leaves chat commands alone" do
    expect(described_class.match("Arie (76561197960497430): !extend")).to be_nil
  end
end
