# typed: true
# frozen_string_literal: true

module LogLineHelper
  INTERESTING_KEYWORDS = %w[killed triggered say connected disconnected suicide rcon score spawned].freeze
  INTERESTING_KEYWORDS_MULTI_WORD = [ "changed role", "Started map", "picked up item" ].freeze

  ACTIONABLE_KEYWORDS = %w[say connected disconnected].freeze
  ACTIONABLE_KEYWORDS_MULTI_WORD = [ "Started map", "Round_Start", "Mini_Round_Start", "Round_Length", "Mini_Round_Length", "Round_Win", "Mini_Round_Win", "Game_Over" ].freeze

  def interesting_line?(log_line)
    return false unless contains_interesting_keyword?(log_line)

    interesting_event?(log_line) || map_start?(log_line) || actionable_line?(log_line)
  end

  def actionable_line?(log_line)
    ACTIONABLE_KEYWORDS.any? { |kw| log_line.include?(kw) } ||
      ACTIONABLE_KEYWORDS_MULTI_WORD.any? { |kw| log_line.include?(kw) }
  end

  private

  def contains_interesting_keyword?(log_line)
    INTERESTING_KEYWORDS.any? { |kw| log_line.include?(kw) } ||
      INTERESTING_KEYWORDS_MULTI_WORD.any? { |kw| log_line.include?(kw) }
  end

  def map_start?(log_line)
    log_line.match?(LogWorker::MAP_START)
  end

  # The logdaemon asks this for every UDP packet, so classify the line once
  # instead of trying each event's regex in turn.
  def interesting_event?(log_line)
    interesting_event_types.include?(TF2LineParser::Parser.type_of(log_line))
  end

  # A feigned death reads as a kill, and has its own event class
  def interesting_event_types
    @interesting_event_types ||= (interesting_events + [ TF2LineParser::Events::FeignDeath ]).to_set.compare_by_identity
  end

  def admin_only_event?(log_line)
    admin_only_events.any? { |event_type| log_line.match?(event_type.regex) }
  end

  def interesting_events
    @interesting_events ||= [
      TF2LineParser::Events::Kill,
      TF2LineParser::Events::PointCapture,
      TF2LineParser::Events::CaptureBlock,
      TF2LineParser::Events::RconCommand,
      TF2LineParser::Events::ConsoleSay,
      TF2LineParser::Events::Say,
      TF2LineParser::Events::Suicide,
      TF2LineParser::Events::RoundWin,
      TF2LineParser::Events::CurrentScore,
      TF2LineParser::Events::RoundStart,
      TF2LineParser::Events::Connect,
      TF2LineParser::Events::Disconnect,
      TF2LineParser::Events::MatchEnd,
      TF2LineParser::Events::FinalScore,
      TF2LineParser::Events::RoundStalemate,
      TF2LineParser::Events::Damage,
      TF2LineParser::Events::PickupItem,
      TF2LineParser::Events::ChargeDeployed,
      TF2LineParser::Events::ChargeReady,
      TF2LineParser::Events::ChargeEnded,
      TF2LineParser::Events::LostUberAdvantage,
      TF2LineParser::Events::MedicDeathEx,
      TF2LineParser::Events::Domination,
      TF2LineParser::Events::Revenge,
      TF2LineParser::Events::Airshot,
      TF2LineParser::Events::AirshotHeal,
      TF2LineParser::Events::HeadshotDamage,
      TF2LineParser::Events::RoleChange,
      TF2LineParser::Events::TeamSay,
      TF2LineParser::Events::Heal,
      TF2LineParser::Events::Assist,
      TF2LineParser::Events::MedicDeath,
      TF2LineParser::Events::Spawn,
      TF2LineParser::Events::RoundLength,
      TF2LineParser::Events::MiniRoundLength,
      TF2LineParser::Events::MiniRoundWin
    ]
  end

  def admin_only_events
    @admin_only_events ||= [
      TF2LineParser::Events::RoleChange,
      TF2LineParser::Events::TeamSay,
      TF2LineParser::Events::ChargeReady,
      TF2LineParser::Events::ChargeDeployed,
      TF2LineParser::Events::ChargeEnded,
      TF2LineParser::Events::LostUberAdvantage,
      TF2LineParser::Events::EmptyUber,
      TF2LineParser::Events::FirstHealAfterSpawn
    ]
  end

  def scoreboard_only_events
    @scoreboard_only_events ||= [
      TF2LineParser::Events::Heal,
      TF2LineParser::Events::Assist,
      TF2LineParser::Events::MedicDeath,
      TF2LineParser::Events::Spawn
    ]
  end

  def scoreboard_only_event?(log_line)
    scoreboard_only_events.any? { |event_type| log_line.match?(event_type.regex) }
  end
end
