# typed: true
# frozen_string_literal: true

class ItemSearchService
  extend T::Sig

  KINDS = %w[weapon cosmetic effect].freeze
  QUALIFIERS = %w[unusual strange vintage genuine haunted collectors australium killstreak valve community].freeze

  sig { params(query: String).void }
  def initialize(query)
    terms = TfItem.normalize(query).split
    named = terms - QUALIFIERS
    @terms = T.let(named.empty? ? terms : named, T::Array[String])
    @unused = T.let([], T::Array[String])
  end

  # Query words missing from the best match, e.g. the effect in "burning team captain".
  sig { returns(T::Array[String]) }
  attr_reader :unused

  sig { returns(T::Array[T::Hash[Symbol, T.untyped]]) }
  def search
    return [] if @terms.empty?

    query = @terms.join(" ")
    ranked = TfItem.nearest(query).filter_map do |item|
      words = item.search_name.split
      # "gun boats" is one word in the item's name, "fan o war" is split differently.
      same = words.include?(@terms.join) || words.join == @terms.join
      scores = same ? @terms.map { 1.0 } : @terms.map { |term| score(term, words) }
      next if scores.count(&:positive?) < required_matches

      [ item, scores, [ -scores.sum, item.search_name == query ? 0 : 1, KINDS.index(item.kind) || KINDS.size, (words - @terms).size, item.defindex ] ]
    end
    ranked = ranked.sort_by(&:last).first(8)
    best_scores = T.cast(ranked.first&.at(1) || [], T::Array[Float])
    @unused = @terms.zip(best_scores).filter_map { |term, score| term if score&.zero? }
    ranked.map { |entry| describe(entry.first) }
  end

  private

  # One or two words must all match, a longer description at least half of them.
  sig { returns(Integer) }
  def required_matches
    [ (@terms.size / 2.0).ceil, [ @terms.size, 2 ].min ].max
  end

  sig { params(term: String, words: T::Array[String]).returns(Float) }
  def score(term, words)
    return 1.0 if words.include?(term) || words.include?("#{term}s")
    return 0.0 if term.length < 4
    return 0.8 if words.any? { |word| word.include?(term) } || words.join.include?(term)
    return 0.5 if words.any? { |word| typo?(term, word) } || (words.size > 1 && typo?(term, words.join))

    0.0
  end

  sig { params(term: String, word: String).returns(T::Boolean) }
  def typo?(term, word)
    limit = term.length > 6 ? 2 : 1
    return false if term[0] != word[0] || (term.length - word.length).abs > limit

    distance = DidYouMean::Levenshtein.distance(term, word)
    return true if distance <= limit

    (distance == 2 && term.chars.sort == word.chars.sort) || false
  end

  sig { params(item: TfItem).returns(T::Hash[Symbol, T.untyped]) }
  def describe(item)
    { name: item.name, type: item.item_type, classes: item.classes.presence || "all", command: item.give_command }
  end
end
