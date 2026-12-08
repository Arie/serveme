# typed: true
# frozen_string_literal: true

class CloudImageBuildWorker
  include Sidekiq::Worker
  sidekiq_options retry: false, queue: "low"

  # Real TF2 versions are 8 digits. Anything smaller means the version lookup
  # failed upstream, and building would tag a junk image (e.g. ":0").
  MIN_PLAUSIBLE_VERSION = 1_000_000

  def perform(cloud_image_build_id)
    @build = CloudImageBuild.find(cloud_image_build_id)
    return if @build.finished?
    return unless SITE_HOST == "serveme.tf"

    name = "tf2-#{@build.id}"
    lock_held = T.let(false, T::Boolean)

    begin
      @build.update!(status: "running", started_at: Time.current)
      @build.broadcast_status

      return mark_invalid_version unless plausible_version?

      return mark_skipped_locked unless ImageBuilder.lock(name)
      lock_held = true

      @build.update!(current_phase: "building")
      @build.broadcast_status
      ImageBuilder.request("tf2", @build.id, version: @build.version, no_cache: @build.no_cache, force_pull: @build.force_pull)
      # The follower releases the lock
      FollowImageBuildWorker.perform_async(name, Time.current.to_i, @build.id)
    rescue StandardError => e
      @build.update!(status: "failed", current_phase: nil, finished_at: Time.current,
                     output: "[ERROR] #{e.class}: #{e.message}\n#{e.backtrace&.first(10)&.join("\n")}\n")
      if lock_held
        ImageBuilder.withdraw(name)
        ImageBuilder.unlock(name)
      end
      @build.broadcast_status
    end
  end

  private

  def plausible_version?
    @build.version.to_i >= MIN_PLAUSIBLE_VERSION
  end

  def mark_invalid_version
    @build.update!(status: "failed", current_phase: nil, finished_at: Time.current,
                   output: "[failed] Implausible TF2 version #{@build.version.inspect} - refusing to build")
    @build.broadcast_status
  end

  def mark_skipped_locked
    @build.update!(status: "skipped_locked", finished_at: Time.current,
                   output: "[skipped] Another build was already running")
    @build.broadcast_status
  end
end
