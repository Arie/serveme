# typed: strict
# frozen_string_literal: true

# The app's side of config/image_builder/serveme-builder
module ImageBuilder
  extend T::Sig

  class Unavailable < StandardError; end

  BASE = "/var/lib/serveme-builder"
  LOG_CHUNK = T.let(64.kilobytes, Integer)
  BUILD_TIMEOUT = T.let(3.hours, ActiveSupport::Duration)
  LOCK_TTL = T.let(4.hours, ActiveSupport::Duration)
  LOCK_KEYS = T.let({
    "tf2" => "cloud_image_build",
    "caddy" => "build_caddy_cloudflare_image",
    "websocket-echo" => "build_websocket_echo_image"
  }.freeze, T::Hash[String, String])
  UNLOCK_SCRIPT = "if redis.call('get', KEYS[1]) == ARGV[1] then return redis.call('del', KEYS[1]) end"

  sig { returns(String) }
  def self.base
    BASE
  end

  sig { params(image: String, number: Integer, version: T.nilable(String), no_cache: T::Boolean, force_pull: T::Boolean).returns(String) }
  def self.request(image, number, version: nil, no_cache: false, force_pull: false)
    spool = File.join(base, "spool")
    raise Unavailable, "Image builder spool #{spool} is missing, is the builder installed?" unless File.directory?(spool)

    name = "#{image}-#{number}"
    body = +""
    body << "version=#{version}\n" if version
    body << "no_cache=#{no_cache ? 1 : 0}\nforce_pull=#{force_pull ? 1 : 0}\n"
    temporary = File.join(spool, ".#{name}.tmp")
    File.write(temporary, body)
    File.rename(temporary, request_path(name))
    name
  end

  sig { params(name: String).returns(T.nilable(String)) }
  def self.status(name)
    read_result(name, "status")
  end

  sig { returns(T::Boolean) }
  def self.busy?
    Dir.glob("*", base: File.join(base, "results")).any? do |name|
      status(name) == "running" && running_for(name) < BUILD_TIMEOUT.to_i
    end
  end

  sig { params(name: String).returns(Integer) }
  def self.running_for(name)
    (Time.current - File.mtime(result_path(name, "status"))).to_i
  end

  sig { params(name: String).returns(T.nilable(String)) }
  def self.digest(name)
    digest = read_result(name, "digest")
    digest if digest&.start_with?("sha256:")
  end

  sig { params(name: String, offset: Integer).returns([ String, Integer ]) }
  def self.log_from(name, offset)
    # read returns nil at the end of the file, whatever the signature says
    bytes = T.let(File.open(result_path(name, "log"), "rb") do |file|
      file.seek(offset)
      file.read(LOG_CHUNK)
    end, T.nilable(String))
    return [ "", offset ] unless bytes

    complete = T.must(bytes.byteslice(0, bytes.bytesize - split_character_bytes(bytes)))
    [ complete.force_encoding(Encoding::UTF_8).scrub.delete("\0"), offset + complete.bytesize ]
  rescue Errno::ENOENT
    [ "", offset ]
  end

  sig { params(name: String).void }
  def self.withdraw(name)
    FileUtils.rm_f(request_path(name))
  end

  sig { params(name: String).returns(T::Boolean) }
  def self.lock(name)
    key = lock_key(name)
    Sidekiq.redis do |conn|
      !!conn.set(key, name, nx: true, ex: LOCK_TTL.to_i) || conn.get(key) == name
    end
  end

  sig { params(name: String).void }
  def self.unlock(name)
    Sidekiq.redis { |conn| conn.call("EVAL", UNLOCK_SCRIPT, 1, lock_key(name), name) }
  end

  sig { params(name: String).returns(String) }
  def self.lock_key(name)
    LOCK_KEYS.fetch(name.rpartition("-").first)
  end

  sig { params(name: String).returns(String) }
  def self.request_path(name)
    File.join(base, "spool", "#{name}.request")
  end

  sig { params(name: String, file: String).returns(String) }
  def self.result_path(name, file)
    File.join(base, "results", name, file)
  end

  sig { params(name: String, file: String).returns(T.nilable(String)) }
  def self.read_result(name, file)
    File.read(result_path(name, file)).strip.presence
  rescue Errno::ENOENT
    nil
  end

  # Length of an unfinished UTF-8 character at the end of the bytes
  sig { params(bytes: String).returns(Integer) }
  def self.split_character_bytes(bytes)
    1.upto([ 3, bytes.bytesize ].min) do |back|
      byte = T.must(bytes.getbyte(-back))
      next if byte & 0xC0 == 0x80

      length = if byte >= 0xF0 then 4
      elsif byte >= 0xE0 then 3
      elsif byte >= 0xC0 then 2
      else 1
      end
      return length > back ? back : 0
    end
    0
  end

  private_class_method :lock_key, :request_path, :result_path, :read_result, :split_character_bytes
end
