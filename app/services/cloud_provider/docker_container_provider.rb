# typed: strict
# frozen_string_literal: true

require "shellwords"

module CloudProvider
  # Shared logic for providers that drive `docker run` directly on an
  # existing host (rather than provisioning a fresh VM). Subclasses
  # supply the executor (local exec vs SSH).
  class DockerContainerProvider < Base
    POOL_CONTAINER_PREFIX = "res-0-cloud-"

    # The tf2 user of the image, as serveme-container passes it.
    CONTAINER_USER = "52000:52000"
    # One argv slot each, none needs shell escaping.
    RUN_FLAGS = T.let([
      "-d", "--net=host",
      "--cap-drop=ALL", "--security-opt", "no-new-privileges",
      "--cgroup-parent=#{GameContainerEgressFilter::SLICE}",
      "--security-opt", "seccomp=/etc/docker/seccomp-tf2.json",
      "--user", CONTAINER_USER
    ].freeze, T::Array[String])

    sig { override.returns(T::Boolean) }
    def self.vm?
      false
    end

    sig { params(cloud_server: CloudServer).returns(String) }
    def container_name(cloud_server)
      "res-#{cloud_server.cloud_reservation_id || 0}-cloud-#{cloud_server.id}"
    end

    sig { overridable.returns(String) }
    def docker_image
      "tf2-cloud-server"
    end

    # Argv for local exec: each element is one argv slot, no shell escaping.
    sig { params(cloud_server: CloudServer).returns(T::Array[String]) }
    def docker_run_argv(cloud_server)
      [
        "docker", "run", *RUN_FLAGS,
        "--name", container_name(cloud_server),
        *ContainerEnv.to_argv_pairs(env_hash(cloud_server)),
        docker_image
      ]
    end

    # Single shell string for SSH exec. Values are shell-escaped; flag
    # names stay literal so SigNoz greps keep working.
    sig { params(cloud_server: CloudServer).returns(String) }
    def docker_run_command(cloud_server)
      parts = [
        "docker run", *RUN_FLAGS,
        "--name #{Shellwords.shellescape(container_name(cloud_server))}",
        *ContainerEnv.to_shell_args(env_hash(cloud_server)),
        docker_image
      ]
      parts.join(" ")
    end

    sig { params(raw: T.nilable(String)).returns(String) }
    def parse_docker_state(raw)
      case raw.to_s.strip
      when "running" then "running"
      when "created", "restarting" then "provisioning"
      when "exited", "dead", "removing" then "stopped"
      else "provisioning"
      end
    end

    private

    sig { params(cloud_server: CloudServer).returns(T::Hash[String, T.untyped]) }
    def env_hash(cloud_server)
      ContainerEnv.build(
        cloud_server,
        ssh_public_key: cloud_server.cloud_ssh_public_key,
        mode: :multi
      )
    end
  end
end
