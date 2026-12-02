# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe TfItemSchema do
  let(:raw) do
    [
      { "defindex" => 18, "name" => "TF_WEAPON_ROCKETLAUNCHER", "item_name" => "Rocket Launcher", "item_class" => "tf_weapon_rocketlauncher", "item_slot" => "primary", "item_type_name" => "Rocket Launcher", "used_by_classes" => [ "Soldier" ] },
      { "defindex" => 205, "name" => "Upgradeable TF_WEAPON_ROCKETLAUNCHER", "item_name" => "Rocket Launcher", "item_class" => "tf_weapon_rocketlauncher", "item_slot" => "primary", "item_type_name" => "Rocket Launcher", "used_by_classes" => [ "Soldier" ] },
      { "defindex" => 126, "name" => "L4D Hat", "item_name" => "Bill's Hat", "item_class" => "tf_wearable", "item_slot" => "misc", "item_type_name" => "Hat" },
      { "defindex" => 5021, "name" => "Decoder Ring", "item_name" => "Mann Co. Supply Crate Key", "item_class" => "tool", "item_slot" => nil }
    ]
  end

  let(:particles) do
    [
      { "system" => "burningplayer_red", "id" => 1, "name" => "Particle 1" },
      { "system" => "superrare_burning1", "id" => 13, "name" => "Burning Flames" },
      { "system" => "superrare_burning1_alt", "id" => 113, "name" => "Burning Flames" },
      { "system" => "utaunt_firework", "id" => 3001, "name" => "Showstopper" }
    ]
  end

  define_method(:stub_steam) do |pages|
    allow(Faraday).to receive(:get) do |url, params|
      body = url == described_class::OVERVIEW_URL ? { "result" => { "attribute_controlled_attached_particles" => particles } } : pages.fetch(params[:start].zero? ? 0 : 1)
      instance_double(Faraday::Response, status: 200, body: body.to_json)
    end
  end

  it "keeps hat effects once, without placeholders and taunt effects" do
    effects = described_class.effects(particles)

    expect(effects.map { |effect| effect[:defindex] }).to eq([ -13 ])
    expect(effects.first).to include(kind: "effect", name: "Burning Flames", search_name: "burning flames")
  end

  it "keeps weapons and cosmetics, preferring the upgradeable stock weapon" do
    items = described_class.compact(raw)

    expect(items.map { |item| item[:defindex] }).to eq([ 205, 126 ])
    expect(items.first).to include(kind: "weapon", slot: 0, classname: "tf_weapon_rocketlauncher", classes: [ "Soldier" ])
    expect(items.last).to include(kind: "cosmetic", name: "Bill's Hat", search_name: "bills hat")
  end

  it "fetches every page, stores the items and drops ones that are gone" do
    TfItem.create!(defindex: 9999, name: "Gone", search_name: "gone", kind: "cosmetic", classname: "tf_wearable")
    stub_steam([ { "result" => { "items" => raw.first(2), "next" => 2 } }, { "result" => { "items" => raw.last(2) } } ])

    expect(described_class.refresh).to eq(3)
    expect(TfItem.order(:defindex).pluck(:defindex)).to eq([ -13, 126, 205 ])
  end

  it "keeps the previous list when Steam returns far fewer items" do
    10.times { |n| TfItem.create!(defindex: 9000 + n, name: "Old #{n}", search_name: "old #{n}", kind: "cosmetic", classname: "tf_wearable") }
    stub_steam([ { "result" => { "items" => raw.first(2) } } ])

    expect { described_class.refresh }.to raise_error(/shrank/)
    expect(TfItem.count).to eq(10)
  end

  it "keeps the previous list when Steam fails" do
    TfItem.create!(defindex: 1, name: "Kept", search_name: "kept", kind: "cosmetic", classname: "tf_wearable")
    allow(Faraday).to receive(:get).and_return(instance_double(Faraday::Response, status: 503, body: ""))

    expect { described_class.refresh }.to raise_error(/503/)
    expect(TfItem.count).to eq(1)
  end
end
