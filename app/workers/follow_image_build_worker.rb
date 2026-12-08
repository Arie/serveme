# typed: true
# frozen_string_literal: true

class FollowImageBuildWorker
  include Sidekiq::Worker
  sidekiq_options retry: false, queue: "low"

  class BuildFailed < StandardError; end

  POLL_INTERVAL = 2.seconds
  POLLS_PER_JOB = 30
  PICKUP_TIMEOUT = 30.minutes
  ERROR_BACKOFF = 10.seconds
  OFFSET_TTL = 1.day
  LOG_TAIL_LINES = 50

  # Sidekiq::Shutdown is not a StandardError: it passes through and requeues the job
  def perform(name, requested_at, build_id = nil)
    @name = name
    @requested_at = requested_at
    @build_id = build_id

    if build_id
      @build = CloudImageBuild.find_by(id: build_id)
      return cleanup if @build.nil? || @build.finished?

      @streamer = CloudImageBuildOutputStreamer.new(@build)
    end

    case (outcome = poll)
    when nil then self.class.perform_async(name, requested_at, build_id)
    when :succeeded then succeed
    else fail_build(outcome.to_s)
    end
  rescue BuildFailed
    raise
  rescue StandardError => e
    recover(e)
  end

  private

  # :succeeded, the reason it failed, or nil to keep following
  def poll
    overdue = T.let(false, T::Boolean)
    POLLS_PER_JOB.times do
      busy = ImageBuilder.busy?
      status = ImageBuilder.status(@name)
      drain_log
      return :succeeded if status == "succeeded"
      return "The image builder reported a failed build" if status == "failed"
      running_for = status == "running" ? ImageBuilder.running_for(@name) : age
      return "The image builder did not finish within 3 hours" if running_for > ImageBuilder::BUILD_TIMEOUT.to_i

      if status.nil? && !busy && age > PICKUP_TIMEOUT
        # Twice in a row: between two builds nothing is running for a moment
        return "The image builder did not pick up the request within 30 minutes, is it running?" if overdue

        overdue = true
      else
        overdue = false
      end
      sleep POLL_INTERVAL.to_i
    end
    nil
  end

  def age
    Time.current.to_i - @requested_at
  end

  def drain_log
    return unless @streamer

    key = offset_key
    offset = Sidekiq.redis { |conn| conn.get(key) }.to_i
    loop do
      text, next_offset = ImageBuilder.log_from(@name, offset)
      break if next_offset == offset

      @streamer.append(text)
      @streamer.flush!
      offset = next_offset
      Sidekiq.redis { |conn| conn.set(key, offset, ex: OFFSET_TTL.to_i) }
    end
  end

  def offset_key
    "image_build_log_offset:#{@name}"
  end

  def succeed
    publish if @build
    cleanup
  end

  def publish
    run_phase("notifying") do
      digest = ImageBuilder.digest(@name)
      if digest
        SiteSetting.set(DockerImagePollWorker::DIGEST_SETTING_KEY, digest)
        Rails.cache.delete("cloud_image_registry_digest")
      end
      SiteSetting.set(DockerImageReadiness::VERSION_SETTING_KEY, @build.version)
      @streamer.append("Notifying other regions...\n")
      notify_other_regions(digest)
      @build.update!(digest: digest) if digest
    end

    run_phase("triggering_pulls") do
      @streamer.append("Queuing pull on all hosts...\n")
      DockerHostImagePullWorker.perform_async
    end

    @streamer.flush!
    @build.update!(status: "succeeded", current_phase: nil, finished_at: Time.current)
    @build.broadcast_status
  rescue StandardError => e
    mark_failed("#{e.class}: #{e.message}\n#{e.backtrace&.first(10)&.join("\n")}")
  end

  def run_phase(phase)
    @build.update!(current_phase: phase)
    @build.broadcast_status
    yield
    @streamer.flush!
  end

  def fail_build(reason)
    ImageBuilder.withdraw(@name)
    mark_failed(reason) if @build && CloudImageBuild.in_progress.exists?(@build.id)
    cleanup
    raise BuildFailed, "#{@name}: #{reason}\n#{log_tail}" unless @build_id
  end

  def mark_failed(reason)
    @build.update!(status: "failed", current_phase: nil, finished_at: Time.current)
    @streamer.append("\n[ERROR] #{reason}\n")
    @streamer.flush!
    @build.broadcast_status
  end

  def recover(error)
    Rails.logger.error "FollowImageBuildWorker: #{@name}: #{error.class}: #{error.message}"
    if age <= ImageBuilder::BUILD_TIMEOUT
      begin
        return self.class.perform_in(ERROR_BACKOFF, @name, @requested_at, @build_id)
      rescue StandardError => e
        Rails.logger.error "FollowImageBuildWorker: #{@name}: could not re-enqueue: #{e.message}"
      end
    end
    give_up(error)
  end

  def give_up(error)
    fail_build("Stopped following the build: #{error.class}: #{error.message}")
  rescue BuildFailed
    raise
  rescue StandardError => e
    Rails.logger.error "FollowImageBuildWorker: #{@name}: could not record the failure: #{e.message}"
    ImageBuilder.unlock(@name)
  end

  def cleanup
    key = offset_key
    Sidekiq.redis { |conn| conn.del(key) }
    ImageBuilder.unlock(@name)
  end

  def log_tail
    tail = +""
    offset = 0
    loop do
      text, next_offset = ImageBuilder.log_from(@name, offset)
      break if next_offset == offset

      tail = (tail + text).lines.last(LOG_TAIL_LINES).join
      offset = next_offset
    end
    tail
  end

  def notify_other_regions(digest)
    current_region = case SITE_HOST
    when "serveme.tf" then :eu
    when "na.serveme.tf" then :na
    when "sea.serveme.tf" then :sea
    when "au.serveme.tf" then :au
    end

    IpLookupSyncWorker::REGIONS.each do |region_key, base_url|
      next if region_key == current_region

      api_key = Rails.application.credentials.dig(:serveme, region_key)
      next unless api_key

      begin
        conn = Faraday.new(url: base_url) do |f|
          f.request :json
          f.options.timeout = 10
          f.options.open_timeout = 5
        end
        conn.post("/api/docker_image_updates") do |req|
          req.headers["Authorization"] = "Bearer #{api_key}"
          req.body = { digest: digest, version: @build.version }.compact.to_json
        end
        @streamer.append("  -> notified #{region_key}\n")
      rescue Faraday::Error => e
        @streamer.append("  -> WARN: #{region_key} notify failed: #{e.message}\n")
      end
    end
  end
end
