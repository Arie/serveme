# typed: true
# frozen_string_literal: true

class WarmPoolWorker
  include Sidekiq::Worker

  sidekiq_options retry: false, queue: "default"

  def perform(action, id)
    case action
    when "fill" then DockerHost.find_by(id: id)&.then { |docker_host| WarmPool.fill(docker_host) }
    when "prepare" then CloudServer.find_by(id: id)&.then { |cloud_server| WarmPool.prepare(cloud_server) }
    when "check" then CloudServer.find_by(id: id)&.then { |cloud_server| WarmPool.check(cloud_server) }
    else raise ArgumentError, "Invalid action: #{action}"
    end
  end
end
