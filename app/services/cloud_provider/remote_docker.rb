# typed: strict
# frozen_string_literal: true

require "net/ssh"
require "shellwords"

module CloudProvider
  class RemoteDocker < DockerContainerProvider
    sig { override.params(starts_at: T.any(Time, ActiveSupport::TimeWithZone), ends_at: T.any(Time, ActiveSupport::TimeWithZone)).returns(T::Hash[String, T::Hash[Symbol, String]]) }
    def self.locations(starts_at: Time.current, ends_at: 2.hours.from_now)
      return {} if DockerImageReadiness.stale?

      DockerHost.active.ordered.each_with_object({}) do |host, hash|
        next if host.full_during?(starts_at, ends_at)

        location = T.must(host.location)
        hash[host.id.to_s] = {
          name: host.city,
          hostname: host.hostname,
          country: location.name,
          flag: location.flag
        }
      end
    end

    sig { override.returns(String) }
    def docker_image
      "serveme/tf2-cloud-server:latest"
    end

    sig { override.params(cloud_server: CloudServer).returns(String) }
    def create_server(cloud_server)
      Rails.logger.info "RemoteDocker: Creating container for cloud_server #{cloud_server.id}"
      docker_host = DockerHost.find(T.must(cloud_server.cloud_location))
      name = container_name(cloud_server)
      pull_cmd = helper_command([ "pull" ], fallback: "timeout 600 docker pull #{docker_image}")
      run_cmd = helper_command(
        [ "start", name ],
        fallback: docker_run_command(cloud_server),
        stdin_lines: env_hash(cloud_server).map { |key, value| "#{key}=#{value.to_s.chomp}" }
      )

      ssh_to_host(docker_host) do |ssh|
        ssh.exec!(pull_cmd)
        output = HostHelper.without_warnings(ssh.exec!(run_cmd).to_s)
        raise "RemoteDocker container failed to start on #{docker_host.ip}: #{output}" if output.strip.empty? || HostHelper.refused?(output)

        Rails.logger.info "RemoteDocker: Created container #{name} on #{docker_host.ip}"
      end

      "#{docker_host.id}:#{name}"
    end

    sig { override.returns(String) }
    def estimated_provision_time
      "about 1 minute"
    end

    sig { override.returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def provision_phases
      [
        { key: "creating_vm", label: "Starting container", icon: "fa-server", seconds: 5 },
        { key: "booting", label: "Waiting for SSH", icon: "fa-terminal", seconds: 5 },
        { key: "configuring", label: "Sending configs", icon: "fa-cog", seconds: 10 },
        { key: "booting_tf2", label: "Starting TF2", icon: "fa-gamepad", seconds: 10 },
        { key: "starting_tf2", label: "Waiting for server", icon: "fa-hourglass-half", seconds: 20 }
      ]
    end

    sig { override.params(provider_id: String).returns(String) }
    def server_status(provider_id)
      docker_host_id, name = provider_id.split(":", 2)
      docker_host = DockerHost.find(T.must(docker_host_id))
      command = helper_command([ "status", T.must(name) ], fallback: "docker inspect -f '{{.State.Status}}' #{Shellwords.shellescape(T.must(name))}")

      output = ssh_to_host(docker_host) do |ssh|
        ssh.exec!(command)
      end

      return "provisioning" if output.nil?

      parse_docker_state(HostHelper.without_warnings(output))
    end

    sig { override.params(provider_id: String).returns(T.nilable(String)) }
    def server_ip(provider_id)
      docker_host_id, = provider_id.split(":", 2)
      DockerHost.find(T.must(docker_host_id)).ip
    end

    sig { override.params(provider_id: String).returns(T::Boolean) }
    def destroy_server(provider_id)
      docker_host_id, name = provider_id.split(":", 2)
      docker_host = DockerHost.find(T.must(docker_host_id))

      Rails.logger.info "RemoteDocker: Destroying container #{name} on #{docker_host.ip}"
      command = helper_command([ "remove", T.must(name) ], fallback: "docker rm -f #{Shellwords.shellescape(T.must(name))}")
      output = ssh_to_host(docker_host) do |ssh|
        ssh.exec!(command)
      end
      # Removing a container that is already gone exits 0 without output
      result = !HostHelper.refused?(output) && output.exitstatus == 0
      Rails.logger.info "RemoteDocker: Destroy container #{name} result: #{result}"
      result
    end

    private

    sig { params(args: T::Array[String], fallback: String, stdin_lines: T::Array[String]).returns(String) }
    def helper_command(args, fallback:, stdin_lines: [])
      HostHelper.command(HostHelper::CONTAINER, args, fallback: fallback, stdin_lines: stdin_lines)
    end

    sig { params(docker_host: DockerHost, block: T.proc.params(ssh: T.untyped).returns(T.untyped)).returns(T.untyped) }
    def ssh_to_host(docker_host, &block)
      docker_host.with_ssh(&block)
    end
  end
end
