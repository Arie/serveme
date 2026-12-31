# typed: true
# frozen_string_literal: true

class ItemSearchService
  extend T::Sig

  KINDS = %w[weapon cosmetic effect].freeze
  QUALIFIERS = %w[unusual strange vintage genuine haunted collectors australium killstreak valve community].freeze
  # Versions that are not part of an item's name, except in the few items named after them ("golden frying pan").
  # They only count when an item has them: without one, the search runs again without them and reports them as unused.
  VERSION_WORDS = %w[robin walker walkers self made selfmade professional specialized gold golden].freeze
  AUSTRALIUM = [ 36, 38, 45, 61, 132, 141, 194, 197, 200, 201, 202, 203, 205, 206, 207, 208, 211, 228, 424 ].freeze
  AUSTRALIUM_ATTRIBUTES = "11 2027=1,542=1"
  # Players say "australian" and "aussie" for Australium, and misspell it: "austrailium", "austrilium", "austrlium".
  # Austria and Austrian are the only other words that start like it.
  AUSTRALIUM_WORD = /\A(aussie|austr(?!ian?s?\z)\w+)\z/

  sig { params(query: String).void }
  def initialize(query)
    terms = TfItem.normalize(query).split.map { |term| term.match?(AUSTRALIUM_WORD) ? "australium" : term }
    named = terms - QUALIFIERS
    @terms = T.let(named.empty? ? terms : named, T::Array[String])
    @australium = T.let(terms.include?("australium"), T::Boolean)
    @unused = T.let([], T::Array[String])
    @version_words = T.let([], T::Array[String])
  end

  # Query words missing from the best match, e.g. the effect in "burning team captain".
  sig { returns(T::Array[String]) }
  attr_reader :unused

  sig { returns(T::Array[T::Hash[Symbol, T.untyped]]) }
  def search
    entries = ranked
    best = entries.first&.first
    @unused = unmatched(entries.first)
    found = entries.map { |entry| describe(entry.first) }
    return golden(T.must(best), found) if best&.kind == "weapon" && (@australium || @unused.intersect?(%w[gold golden]))

    other = { "cosmetic" => "effect", "effect" => "cosmetic" }[best&.kind]
    partner, rest = other && @unused.any? ? self.class.new(@unused.join(" ")).first_of(other) : nil
    return found unless partner

    @unused = T.must(rest)
    hat, effect = other == "effect" ? [ T.must(best), partner ] : [ partner, T.must(best) ]
    found[0] = describe(hat).merge(command: "#{hat.give_command} 5 134=#{-effect.defindex}", effect: effect.name)
    found
  end

  sig { params(best: TfItem, found: T::Array[T::Hash[Symbol, T.untyped]]).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
  def golden(best, found)
    if AUSTRALIUM.include?(best.defindex)
      @unused -= %w[gold golden]
      T.must(found.first).merge!(command: "#{best.give_command} #{AUSTRALIUM_ATTRIBUTES}", version: "Australium")
    elsif @australium
      T.must(found.first)[:version] = "plain, this weapon has no Australium version"
    end
    found
  end

  sig { params(kind: String).returns(T.nilable([ TfItem, T::Array[String] ])) }
  def first_of(kind)
    entry = ranked.find { |found| found.first.kind == kind }
    entry && [ entry.first, unmatched(entry) ]
  end

  private

  sig { returns(T::Array[[ TfItem, T::Array[Float] ]]) }
  def ranked
    found = rank
    named = @terms - VERSION_WORDS
    return found if found.any? || named.empty? || named == @terms

    @version_words = @terms - named
    @terms = named
    rank
  end

  sig { returns(T::Array[[ TfItem, T::Array[Float] ]]) }
  def rank
    return [] if @terms.empty?

    query = @terms.join(" ")
    found = TfItem.nearest(query).filter_map do |item|
      words = item.search_name.split
      # "gun boats" is one word in the item's name, "fan o war" is split differently.
      same = words.include?(@terms.join) || words.join == @terms.join
      scores = same ? @terms.map { 1.0 } : @terms.map { |term| score(term, words) }
      next if scores.count(&:positive?) < required_matches

      [ item, scores, [ -scores.sum, item.search_name == query ? 0 : 1, KINDS.index(item.kind) || KINDS.size, (words - @terms).size, item.defindex ] ]
    end
    found.sort_by(&:last).first(8).map { |entry| [ entry[0], entry[1] ] }
  end

  sig { params(entry: T.nilable([ TfItem, T::Array[Float] ])).returns(T::Array[String]) }
  def unmatched(entry)
    @terms.zip(entry&.last || []).filter_map { |term, score| term if score&.zero? } + @version_words
  end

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
