# typed: strict
# frozen_string_literal: true

class TfItem < ActiveRecord::Base
  extend T::Sig

  sig { params(text: String).returns(String) }
  def self.normalize(text)
    I18n.transliterate(text).downcase.gsub(/['’.]/, "").gsub(/[^a-z0-9]+/, " ").strip.delete_prefix("the ")
  end

  # Trigram distance to the whole name and to any run of words in it.
  sig { params(query: String, limit: Integer).returns(T::Array[TfItem]) }
  def self.nearest(query, limit = 40)
    whole = order(Arel.sql(sanitize_sql_array([ "search_name <-> ?", query ]))).limit(limit)
    partial = order(Arel.sql(sanitize_sql_array([ "search_name <->> ?", query ]))).limit(limit)
    (whole.to_a + partial.to_a).uniq
  end

  sig { returns(String) }
  def give_command
    if kind == "weapon"
      "sm_giveweapon <target> #{slot} #{classname} #{defindex}"
    elsif kind == "effect"
      "append to the sm_givehat command of the hat: 5 134=#{-defindex}"
    else
      "sm_givehat <target> #{defindex}"
    end
  end
end
