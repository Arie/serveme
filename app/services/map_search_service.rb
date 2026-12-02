# typed: true
# frozen_string_literal: true

class MapSearchService
  extend T::Sig

  sig { params(query: String).void }
  def initialize(query)
    @query = query.downcase
    @terms = @query.split(/[\s_]+/).reject(&:empty?)
  end

  sig { returns(T::Array[String]) }
  def search
    return [] if @query.empty?

    maps = MapUpload.available_maps
    league_maps = LeagueMaps.all_league_maps

    # An exact match goes first but must not hide the rest: searching "arena" should
    # still surface arena_badlands and friends, not just the map named "arena".
    exact_matches = maps.select { |map| map.downcase == @query }

    # More matching terms first: "ulti fira" finds ulti_fira.
    ranked = maps.each_with_index.filter_map do |map, index|
      name = map.downcase
      coverage = term_coverage(name, name.split("_"))
      [ map, -coverage, -calculate_score(name, league_maps), index ] if coverage > 0
    end
    ranked = ranked.sort_by { |entry| entry.drop(1) }.map(&:first)

    (exact_matches + ranked).uniq.first(10)
  end

  private

  # --- Main Scoring Logic ---

  sig { params(map: String, league_maps: T::Array[String]).returns(Float) }
  def calculate_score(map, league_maps)
    map_terms = map.split("_")

    map_name_no_prefix = map_terms[1..-1]&.join("_").to_s
    total_score = 0.0

    total_score += calculate_league_bonus(map, league_maps)
    total_score += calculate_exact_term_bonus(map)
    total_score += calculate_prefix_bonus(map_terms)
    total_score += calculate_map_name_bonus(map_name_no_prefix)
    total_score += calculate_version_bonus(map)
    total_score += calculate_fuzzy_partial_score(map_terms)

    total_score
  end

  # --- Term Matching ---

  sig { params(map: String, map_terms: T::Array[String]).returns(Float) }
  def term_coverage(map, map_terms)
    @terms.sum do |term|
      if map.include?(term)
        1.0
      elsif map_terms.any? { |part| fuzzy_match?(term, part) }
        0.5
      else
        0.0
      end
    end
  end

  sig { params(term: String, part: String).returns(T::Boolean) }
  def fuzzy_match?(term, part)
    return true if levenshtein_distance(term, part) <= max_distance(term)

    # A typo in a shortened name: "gullz" for gullywash
    term.length >= 4 && part.length > term.length && levenshtein_distance(term, T.must(part[0, term.length])) <= 1
  end

  sig { params(term: String).returns(Integer) }
  def max_distance(term)
    case term.length
    when 0..5 then 1
    when 6..8 then 2
    else 3
    end
  end

  # --- Scoring Helper Methods ---

  sig { params(map: String, league_maps: T::Array[String]).returns(Float) }
  def calculate_league_bonus(map, league_maps)
    league_maps.include?(map) ? 70.0 : 0.0
  end

  sig { params(map: String).returns(Float) }
  def calculate_exact_term_bonus(map)
    # Bonus for each query term found anywhere in the map name
    @terms.count { |term| map.include?(term) } * 40.0
  end

  sig { params(map_terms: T::Array[String]).returns(Float) }
  def calculate_prefix_bonus(map_terms)
    # Bonus if the first query term matches the map prefix (e.g., cp_, koth_)
    @terms.first == map_terms.first ? 40.0 : 0.0
  end

  sig { params(map_name_no_prefix: String).returns(Float) }
  def calculate_map_name_bonus(map_name_no_prefix)
    # Significant bonus if query terms (after first) exactly match the map name without prefix
    query_name = @terms[1..-1]&.join("_")
    (@terms.length > 1 && map_name_no_prefix == query_name) ? 100.0 : 0.0
  end

  sig { params(map: String).returns(Float) }
  def calculate_version_bonus(map)
    score = 0.0
    if map =~ /_f\d+/
      if (match = map.match(/_f(\d+)/))
        version_num = match[1].to_i
        score += 30 + version_num
      end
    elsif map.include?("final")
      score += 20
    elsif map.include?("pro") || map =~ /_rc\d+/
      score += 10
    end
    score
  end

  sig { params(map_terms: T::Array[String]).returns(Float) }
  def calculate_fuzzy_partial_score(map_terms)
    score = 0.0
    @terms.each do |term|
      map_terms.each do |part|
        # Skip prefix matches as they're handled by calculate_prefix_bonus
        next if part == map_terms.first && [ "cp", "koth" ].include?(part)

        distance = levenshtein_distance(term, part)
        max_length = [ term.length, part.length ].max

        if distance <= max_distance(term) && distance > 0
          similarity_score = 1.0 - (distance.to_f / max_length)
          score += 30 * similarity_score
        end

        # Partial matching score (only if not exact part match)
        if (part.include?(term) || term.include?(part)) && distance > 0
          score += 15
        end
      end
    end
    score
  end

  # --- Levenshtein Distance Calculation ---

  sig { params(str1: String, str2: String).returns(Integer) }
  def levenshtein_distance(str1, str2)
    m = str1.length
    n = str2.length
    return m if n == 0
    return n if m == 0

    matrix = Array.new(m + 1) { Array.new(n + 1) }

    (0..m).each { |i| matrix[i][0] = i }
    (0..n).each { |j| matrix[0][j] = j }

    (1..n).each do |j|
      (1..m).each do |i|
        if str1[i - 1] == str2[j - 1]
          matrix[i][j] = matrix[i - 1][j - 1]
        else
          matrix[i][j] = [
            matrix[i - 1][j],
            matrix[i][j - 1],
            matrix[i - 1][j - 1]
          ].min + 1
          # Swapped neighbours ("oighuv" for oihguv) count as one typo
          if i > 1 && j > 1 && str1[i - 1] == str2[j - 2] && str1[i - 2] == str2[j - 1]
            matrix[i][j] = [ matrix[i][j], matrix[i - 2][j - 2] + 1 ].min
          end
        end
      end
    end

    matrix[m][n]
  end
end
