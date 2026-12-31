# typed: true
# frozen_string_literal: true

# The last things players said in public chat, read from the end of the
# reservation's streaming log.
class RecentChat
  extend T::Sig

  LIMIT = 20
  MAX_LENGTH = 200
  MAX_NAME_LENGTH = 64
  MAX_AGE = 10.minutes
  TAIL_BYTES = 2.megabytes
  # Any player tag, whatever follows it: <userid><steam id><team>"
  PLAYER_TAG = /<\d+><(?:\[U:\d:\d+\]|STEAM_[\d:]+|BOT|Console)><[^<>"]*>"/
  TIMESTAMP = %r{\AL (\d\d/\d\d/\d{4} - \d\d:\d\d:\d\d): }
  LINE = %r{\AL (?<stamp>\d\d/\d\d/\d{4} - (?<time>\d\d:\d\d:\d\d)): "(?<player>[^"]+)<\d+><(?:\[U:\d:\d+\]|STEAM_[\d:]+)><[^<>"]*>" say "(?<message>.*)"\s*\z}
  # LogWorker accepts whitespace before a command, see its AI_COMMAND
  # The one secret here the model does not have. The server's own password is in its connect info,
  # so a plain "password scrim1" stays readable. LogLineFormatter only knows the lower case cvar.
  RCON_PASSWORD = /\b(rcon_password)\s+(?:"[^"]*"|\S+)/i
  # Control characters, line separators and the marks that reorder text
  UNPRINTABLE = /[[:cntrl:]\u2028\u2029\u200E\u200F\u202A-\u202E\u2066-\u2069]/
  CHAT_COMMAND = /\A\s*(?:[!.\/]\w|rcon\s)/i

  sig { params(reservation: Reservation).void }
  def initialize(reservation)
    @reservation = reservation
  end

  sig { returns(T::Array[T::Hash[Symbol, String]]) }
  def messages
    lines = tail
    newest = lines.reverse_each.lazy.filter_map { |line| stamp(line[TIMESTAMP, 1]) }.first
    return [] unless newest

    lines.filter_map { |line| parse(line, newest.ago(MAX_AGE)) }.last(LIMIT)
  end

  private

  sig { params(line: String, oldest: Time).returns(T.nilable(T::Hash[Symbol, String])) }
  def parse(line, oldest)
    # A second player tag, in the name or in the message, is how a chat line is faked.
    return unless line.scan(PLAYER_TAG).size == 1

    match = line.match(LINE)
    return if match.nil? || T.must(match[:message]).match?(CHAT_COMMAND) || T.must(match[:player]).length > MAX_NAME_LENGTH

    said_at = stamp(match[:stamp])
    return if said_at.nil? || said_at < oldest

    { time: T.must(match[:time]), player: clean(T.must(match[:player])), message: clean(T.must(match[:message])).first(MAX_LENGTH) }
  end

  # Names are typed by players as well, so they get the same treatment as messages.
  sig { params(text: String).returns(String) }
  def clean(text)
    LogLineFormatter.sanitize_sensitive_data(text.gsub(UNPRINTABLE, "")).gsub(RCON_PASSWORD) { "#{Regexp.last_match(1)} *****" }
  end

  # The game server's own clock, only ever compared with other lines of the same log.
  sig { params(text: T.nilable(String)).returns(T.nilable(Time)) }
  def stamp(text)
    text && Time.strptime("#{text} UTC", "%m/%d/%Y - %H:%M:%S %Z")
  rescue ArgumentError
    nil
  end

  sig { returns(T::Array[String]) }
  def tail
    path = StreamingLog.readable_path(@reservation.logsecret)
    return [] unless File.exist?(path)

    File.open(path, "rb") do |file|
      cut = file.size > TAIL_BYTES
      file.seek(-TAIL_BYTES, IO::SEEK_END) if cut
      lines = file.read.to_s.force_encoding(Encoding::UTF_8).scrub.lines(chomp: true)
      cut ? lines.drop(1) : lines
    end
  end
end
