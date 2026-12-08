# typed: true
# frozen_string_literal: true

class BuildWebsocketEchoImageWorker
  include Sidekiq::Worker
  sidekiq_options retry: false, queue: "low"

  def perform
    return unless SITE_HOST == "serveme.tf"

    number = Time.current.to_i
    name = "websocket-echo-#{number}"
    return unless ImageBuilder.lock(name)

    begin
      ImageBuilder.request("websocket-echo", number)
      FollowImageBuildWorker.perform_async(name, number)
    rescue StandardError
      ImageBuilder.withdraw(name)
      ImageBuilder.unlock(name)
      raise
    end
  end
end
