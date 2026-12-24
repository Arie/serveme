# typed: false
# frozen_string_literal: true

require 'spec_helper'

describe AiPersonality do
  it 'keeps the same personality for a reservation' do
    expect(described_class.name_for(1576787)).to eq(described_class::ALL.keys[Zlib.crc32("1576787") % described_class::ALL.size])
    expect(described_class.prompt_for(1576787)).to eq(described_class.prompt_for(1576787))
  end

  it 'uses every personality' do
    expect((1..100).map { |id| described_class.name_for(id) }.uniq).to match_array(described_class::ALL.keys)
  end

  it 'gives a reservation without an id a personality' do
    expect(described_class.prompt_for(nil)).to include("YOUR PERSONALITY")
  end
end
