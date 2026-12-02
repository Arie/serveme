# typed: true
# frozen_string_literal: true

class TfItemSchema
  extend T::Sig

  URL = "https://api.steampowered.com/IEconItems_440/GetSchemaItems/v1/"
  OVERVIEW_URL = "https://api.steampowered.com/IEconItems_440/GetSchemaOverview/v1/"
  TAUNT_EFFECTS = 3000
  SLOTS = T.let({ "primary" => 0, "secondary" => 1, "melee" => 2 }.freeze, T::Hash[String, Integer])

  sig { returns(Integer) }
  def self.refresh
    rows = compact(fetch)
    return 0 if rows.empty?

    rows += effects(fetch_effects)
    raise "Steam item schema shrank from #{TfItem.count} to #{rows.size} items" if rows.size < TfItem.count / 2

    TfItem.transaction do
      TfItem.upsert_all(rows, unique_by: :defindex)
      TfItem.where.not(defindex: rows.map { |row| row[:defindex] }).delete_all
    end
    rows.size
  end

  sig { returns(T.nilable(String)) }
  def self.api_key
    ENV["STEAM_API_KEY"] || Rails.application.credentials.dig(:steam, :api_key)
  end

  sig { returns(T::Array[T::Hash[String, T.untyped]]) }
  def self.fetch
    items = []
    start = T.let(0, T.nilable(Integer))
    while start
      response = Faraday.get(URL, { key: api_key, language: "en", start: start })
      raise "Steam item schema request failed with #{response.status}" unless response.status == 200

      result = JSON.parse(response.body).fetch("result")
      items.concat(result.fetch("items"))
      start = result["next"]
    end
    items
  end

  sig { params(raw: T::Array[T::Hash[String, T.untyped]]).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
  def self.compact(raw)
    kept = raw.filter_map do |item|
      kind = kind_of(item)
      next unless kind && item["item_name"].present?

      {
        defindex: item["defindex"],
        name: item["item_name"],
        search_name: TfItem.normalize(item["item_name"]),
        kind: kind,
        classname: item["item_class"],
        slot: SLOTS[item["item_slot"]],
        item_type: item["item_type_name"],
        classes: Array(item["used_by_classes"]),
        upgradeable: item["name"].to_s.start_with?("Upgradeable")
      }
    end
    # Stock weapons exist twice, the "Upgradeable" one is what players carry.
    kept.group_by { |item| [ item[:name], item[:classname] ] }.map do |_, same|
      T.must(same.min_by { |item| [ item[:upgradeable] ? 0 : 1, item[:defindex] ] }).except(:upgradeable)
    end
  end

  sig { returns(T::Array[T::Hash[String, T.untyped]]) }
  def self.fetch_effects
    response = Faraday.get(OVERVIEW_URL, { key: api_key, language: "en" })
    raise "Steam schema overview request failed with #{response.status}" unless response.status == 200

    JSON.parse(response.body).fetch("result").fetch("attribute_controlled_attached_particles")
  end

  # Negative defindex keeps effects apart from items.
  sig { params(raw: T::Array[T::Hash[String, T.untyped]]).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
  def self.effects(raw)
    raw.select { |effect| effect["id"] < TAUNT_EFFECTS && !effect["name"].to_s.match?(/\AParticle \d+\z/) }.uniq { |effect| effect["name"] }.map do |effect|
      { defindex: -effect["id"], name: effect["name"], search_name: TfItem.normalize(effect["name"]), kind: "effect", classname: effect["system"], slot: nil, item_type: "Unusual effect", classes: [] }
    end
  end

  sig { params(item: T::Hash[String, T.untyped]).returns(T.nilable(String)) }
  def self.kind_of(item)
    item_class = item["item_class"].to_s
    if item_class == "tf_wearable"
      "cosmetic"
    elsif SLOTS.key?(item["item_slot"]) && (item_class.start_with?("tf_weapon_") || item_class == "saxxy")
      "weapon"
    end
  end
end
