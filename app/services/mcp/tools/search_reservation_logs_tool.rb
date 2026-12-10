# typed: strict
# frozen_string_literal: true

module Mcp
  module Tools
    class SearchReservationLogsTool < BaseTool
      extend T::Sig

      MAX_SEARCH_TERM_LENGTH = 200
      RELEVANT_PATTERNS = [
        '" say "',
        '" say_team "',
        "connected,",
        "disconnected",
        'joined team "',
        'changed role to "',
        'spawned as "',
        "entered the game",
        "kicked",
        "banned",
        "Log file",
        "World triggered",
        "Team ",
        'triggered "round_',
        "rcon",
        "server_cvar"
      ].freeze

      sig { override.returns(String) }
      def self.tool_name
        "search_reservation_logs"
      end

      sig { override.returns(String) }
      def self.description
        "Search through reservation log files using ripgrep. Can search a single reservation by ID, " \
        "or search across multiple reservations a player participated in by Steam ID. " \
        "Useful for investigating players, finding chat messages, connection events, or any text in server logs."
      end

      sig { override.returns(T::Hash[Symbol, T.untyped]) }
      def self.input_schema
        {
          type: "object",
          properties: {
            reservation_id: {
              type: "integer",
              description: "The reservation ID to search logs for"
            },
            search_term: {
              type: "string",
              description: "Text to search for in the log file (case-insensitive, fixed-string match). " \
                          "If omitted, returns the last lines of the log file."
            },
            context_lines: {
              type: "integer",
              description: "Number of context lines to show around each match (default: 0)",
              default: 0
            },
            max_results: {
              type: "integer",
              description: "Maximum number of lines to return (default: 200)",
              default: 200
            },
            offset: {
              type: "integer",
              description: "Number of matches to skip before returning results (for pagination, default: 0). " \
                          "With steam_uid, matches are counted across the searched reservations.",
              default: 0
            },
            steam_uid: {
              type: "string",
              description: "Steam ID64 to search logs across all recent reservations the player participated in. " \
                          "When provided, searches across multiple reservations and filters results to only show " \
                          "lines from this player (matched by their SteamID3). Requires search_term."
            },
            reservations_limit: {
              type: "integer",
              description: "Maximum number of recent reservations to search when using steam_uid (default: 10, max: 25)",
              default: 10
            },
            reservations_offset: {
              type: "integer",
              description: "Number of the player's most recent reservations to skip when using steam_uid, " \
                          "to reach older history (default: 0)",
              default: 0
            }
          }
        }
      end

      sig { override.returns(Symbol) }
      def self.required_role
        :admin
      end

      sig { override.params(params: T::Hash[Symbol, T.untyped]).returns(T::Hash[Symbol, T.untyped]) }
      def execute(params)
        steam_uid = params[:steam_uid]&.to_s&.presence

        if steam_uid
          return search_across_reservations(params, steam_uid)
        end

        reservation_id = params[:reservation_id]
        return { error: "Either reservation_id or steam_uid is required" } if reservation_id.blank?

        reservation = Reservation.find_by(id: reservation_id)
        return { error: "Reservation ##{reservation_id} not found" } unless reservation

        log_file = log_file_path(reservation)
        return { error: "No log file found for reservation ##{reservation_id}" } unless log_file && File.exist?(log_file)

        search_term = params[:search_term]&.to_s&.presence
        context_lines = [ params.fetch(:context_lines, 0).to_i, 10 ].min
        max_results = [ params.fetch(:max_results, 200).to_i, 1000 ].min
        offset = [ params.fetch(:offset, 0).to_i, 0 ].max

        total_lines = count_lines(log_file)

        if search_term
          search_log(log_file, search_term, context_lines, max_results, offset, reservation_id, total_lines)
        else
          tail_log(log_file, max_results, offset, reservation_id, total_lines)
        end
      end

      private

      sig { params(reservation: Reservation).returns(T.nilable(String)) }
      def log_file_path(reservation)
        return nil if reservation.logsecret.blank?

        path = StreamingLog.readable_path(reservation.logsecret)
        File.exist?(path) ? path : nil
      end

      sig { params(log_file: String).returns(Integer) }
      def count_lines(log_file)
        count = 0
        File.open(log_file, "rb") do |f|
          while (chunk = f.read(1_048_576))
            count += chunk.count("\n")
          end
        end
        count
      end

      sig { params(log_file: String, search_term: String, context_lines: Integer, max_results: Integer, offset: Integer, reservation_id: T.untyped, total_lines: Integer, player_filter: T.nilable(String)).returns(T::Hash[Symbol, T.untyped]) }
      def search_log(log_file, search_term, context_lines, max_results, offset, reservation_id, total_lines, player_filter: nil)
        sanitized_term = sanitize_search_term(search_term)
        return { error: "Invalid search term" } if sanitized_term.blank?

        args = [ "rg", "--text", "--line-number", "--ignore-case", "--fixed-strings" ]
        args += [ "-C", context_lines.to_s ] if context_lines > 0
        args += [ "-e", sanitized_term, "--", log_file ]

        lines = []
        skipped = 0
        IO.popen(args) do |io|
          io.each_line do |line|
            next unless relevant_line?(line)
            next if player_filter && !line.include?(player_filter)

            if skipped < offset
              skipped += 1
            else
              lines << line.chomp
              break if lines.size >= max_results
            end
          end
        end

        {
          reservation_id: reservation_id,
          log_file: File.basename(log_file),
          total_lines: total_lines,
          offset: offset,
          skipped: skipped,
          match_count: lines.size,
          truncated: lines.size >= max_results,
          lines: lines
        }
      end

      sig { params(log_file: String, max_results: Integer, offset: Integer, reservation_id: T.untyped, total_lines: Integer).returns(T::Hash[Symbol, T.untyped]) }
      def tail_log(log_file, max_results, offset, reservation_id, total_lines)
        all_lines = File.readlines(log_file).map(&:chomp).select { |line| relevant_line?(line) }
        if offset > 0
          lines = all_lines.drop(offset).first(max_results)
        else
          lines = all_lines.last(max_results)
        end

        {
          reservation_id: reservation_id,
          log_file: File.basename(log_file),
          total_lines: total_lines,
          offset: offset,
          lines: lines,
          truncated: offset > 0 ? (offset + lines.size < all_lines.size) : (all_lines.size > max_results)
        }
      end

      sig { params(line: String).returns(T::Boolean) }
      def relevant_line?(line)
        RELEVANT_PATTERNS.any? { |pattern| line.include?(pattern) }
      end

      sig { params(term: String).returns(T.nilable(String)) }
      def sanitize_search_term(term)
        term = term[0, MAX_SEARCH_TERM_LENGTH]
        T.must(term).encode("UTF-8", invalid: :replace, undef: :replace, replace: "").presence
      end

      sig { params(params: T::Hash[Symbol, T.untyped], steam_uid: String).returns(T::Hash[Symbol, T.untyped]) }
      def search_across_reservations(params, steam_uid)
        search_term = params[:search_term]&.to_s&.presence
        return { error: "search_term is required when searching by steam_uid" } unless search_term

        steam_id3 = begin
          SteamCondenser::Community::SteamId.community_id_to_steam_id3(steam_uid.to_i)
        rescue StandardError
          return { error: "Invalid steam_uid: #{steam_uid}" }
        end

        reservations_limit = [ params.fetch(:reservations_limit, 10).to_i, 25 ].min
        context_lines = [ params.fetch(:context_lines, 0).to_i, 10 ].min
        max_results = [ params.fetch(:max_results, 200).to_i, 1000 ].min
        offset = [ params.fetch(:offset, 0).to_i, 0 ].max
        reservations_offset = [ params.fetch(:reservations_offset, 0).to_i, 0 ].max

        reservations = Reservation
          .joins(:reservation_players)
          .where(reservation_players: { steam_uid: steam_uid })
          .order(starts_at: :desc)
          .limit(reservations_limit)
          .offset(reservations_offset)
          .select("reservations.id, reservations.logsecret, reservations.starts_at")
          .distinct

        results_by_reservation = []
        total_match_count = 0
        reservations_searched = 0
        remaining_offset = offset

        reservations.each do |reservation|
          break if total_match_count >= max_results

          log_file = log_file_path(reservation)
          next unless log_file && File.exist?(log_file)

          remaining = max_results - total_match_count
          total_lines = count_lines(log_file)
          result = search_log(log_file, search_term, context_lines, remaining, remaining_offset, reservation.id, total_lines, player_filter: steam_id3)

          next if result[:error]

          reservations_searched += 1
          remaining_offset -= result[:skipped]
          next if result[:lines].empty?

          total_match_count += result[:lines].size
          results_by_reservation << result
        end

        {
          steam_uid: steam_uid,
          steam_id3: steam_id3,
          reservations_searched: reservations_searched,
          reservations_offset: reservations_offset,
          offset: offset,
          total_match_count: total_match_count,
          truncated: total_match_count >= max_results,
          results_by_reservation: results_by_reservation
        }
      end
    end
  end
end
