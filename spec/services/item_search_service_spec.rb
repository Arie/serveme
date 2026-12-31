# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe ItemSearchService do
  define_method(:item) do |defindex, name, classname, slot = nil|
    TfItem.create!(defindex: defindex, name: name, search_name: TfItem.normalize(name), kind: slot ? "weapon" : "cosmetic", classname: classname, slot: slot)
  end

  before do
    item(205, "Rocket Launcher", "tf_weapon_rocketlauncher", 0)
    item(658, "Festive Rocket Launcher", "tf_weapon_rocketlauncher", 0)
    item(127, "Direct Hit", "tf_weapon_rocketlauncher_directhit", 0)
    item(416, "Market Gardener", "tf_weapon_shovel", 2)
    item(211, "Medi Gun", "tf_weapon_medigun", 1)
    item(202, "Minigun", "tf_weapon_minigun", 0)
    item(37, "Übersaw", "tf_weapon_bonesaw", 2)
    item(1071, "Golden Frying Pan", "saxxy", 2)
    item(46, "Bonk! Atomic Punch", "tf_weapon_lunchbox_drink", 1)
    item(106, "Bonk Helm", "tf_wearable")
    item(126, "Bill's Hat", "tf_wearable")
    item(378, "Team Captain", "tf_wearable")
    item(116, "Ghastlierest Gibus", "tf_wearable")
    item(30488, "Kriegsmaschine-9000", "tf_wearable")
    item(30306, "Road Block", "tf_wearable")
  end

  define_method(:commands) do |query|
    described_class.new(query).search.map { |found| found[:command] }
  end

  it "returns the command that gives the item" do
    expect(commands("direct hit")).to eq([ "sm_giveweapon <target> 0 tf_weapon_rocketlauncher_directhit 127" ])
    expect(commands("gibus")).to eq([ "sm_givehat <target> 116" ])
  end

  it "puts the plain item before its variants and weapons before cosmetics" do
    expect(commands("rocket launcher")).to eq([ "sm_giveweapon <target> 0 tf_weapon_rocketlauncher 205", "sm_giveweapon <target> 0 tf_weapon_rocketlauncher 658" ])
    expect(commands("bonk").first).to include("46")
  end

  it "tolerates typos, swapped letters, missing apostrophes, accents and joined or split words" do
    expect(commands("market gardner").first).to include("416")
    expect(commands("rokcet luancher").first).to include("205")
    expect(commands("driect hit").first).to include("127")
    expect(commands("bills hat").first).to include("126")
    expect(commands("uber saw").first).to include(" 37")
    expect(commands("medigun").first).to include("211")
    expect(commands("golden pan").first).to include("saxxy 1071")
  end

  it "puts an unusual effect named with the hat in the hat's command" do
    TfItem.create!(defindex: -13, name: "Burning Flames", search_name: "burning flames", kind: "effect", classname: "superrare_burning1")
    search = described_class.new("unusual burning team captain")

    expect(search.search.first).to include(command: "sm_givehat <target> 378 5 134=13", effect: "Burning Flames")
    expect(search.unused).to eq([])
    expect(commands("burnin flames team captain").first).to eq("sm_givehat <target> 378 5 134=13")
    expect(commands("burning flames gibus").first).to eq("sm_givehat <target> 116 5 134=13")
    expect(commands("burning")).to eq([ "append to the sm_givehat command of the hat: 5 134=13" ])
  end

  it "reports the words that are neither in the hat's name nor an effect" do
    search = described_class.new("shimmering team captain")

    expect(search.search.first).to eq(name: "Team Captain", type: nil, classes: "all", command: "sm_givehat <target> 378")
    expect(search.unused).to eq([ "shimmering" ])
  end

  it "finds a one-word weapon asked for with a version that is not in its name, and reports the version as unused" do
    {
      "robin walker's minigun" => %w[robin walkers],
      "self-made minigun" => %w[self made],
      "professional killstreak minigun" => %w[professional],
      "specialized minigun" => %w[specialized]
    }.each do |query, version|
      search = described_class.new(query)

      expect(search.search.first).to include(command: "sm_giveweapon <target> 0 tf_weapon_minigun 202"), query
      expect(search.unused).to eq(version), query
    end
  end

  it "takes gold for Australium on a one-word weapon too, and still finds the items named golden" do
    expect(commands("golden minigun").first).to end_with("202 11 2027=1,542=1")
    expect(commands("gold minigun").first).to end_with("202 11 2027=1,542=1")
    expect(commands("golden pan").first).to include("saxxy 1071")
    expect(described_class.new("golden").search.first).to include(name: "Golden Frying Pan")
    expect(commands("robin walker")).to eq([])
  end

  it "gives the Australium version of the weapons that have one" do
    expect(described_class.new("australium rocket launcher").search.first).to include(command: "sm_giveweapon <target> 0 tf_weapon_rocketlauncher 205 11 2027=1,542=1", version: "Australium")
    expect(commands("golden rocket launcher").first).to end_with("205 11 2027=1,542=1")
    expect(commands("australian medigun").first).to eq("sm_giveweapon <target> 1 tf_weapon_medigun 211 11 2027=1,542=1")
    expect(commands("aussie minigun").first).to end_with("202 11 2027=1,542=1")
    expect(commands("austrailium rocket launcher").first).to end_with("205 11 2027=1,542=1")
    %w[austrilium austrlium austrlian austrialium].each do |misspelled|
      expect(commands("#{misspelled} rocket launcher").first).to end_with("205 11 2027=1,542=1")
    end
    %w[austrian austria austrians].each do |other|
      expect(commands("#{other} rocket launcher").first).to end_with("rocketlauncher 205")
    end
    expect(commands("golden frying pan").first).to eq("sm_giveweapon <target> 2 saxxy 1071")
    expect(described_class.new("australium direct hit").search.first).to include(command: "sm_giveweapon <target> 0 tf_weapon_rocketlauncher_directhit 127", version: /no Australium version/)
  end

  it "ignores quality words" do
    expect(commands("unusual team captain")).to eq([ "sm_givehat <target> 378" ])
    expect(commands("strange festive rocket launcher").first).to include("658")
  end

  it "does not match on one word of two, a number alone or a different first letter" do
    expect(commands("portal gun")).to be_empty
    expect(commands("banhammer 9000")).to be_empty
    expect(commands("glock")).to be_empty
    expect(commands("bon")).to be_empty
  end

  it "finds nothing for an unknown item or an empty query" do
    expect(commands("xyzzy")).to be_empty
    expect(commands("")).to be_empty
  end
end
