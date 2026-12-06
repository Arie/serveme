# typed: true
# frozen_string_literal: true

# Temporary VM that pulls the game image, reached over SSH on a host key we generated.
class CloudSnapshotVm
  extend T::Sig

  SETUP_COMMANDS = [ "docker pull serveme/tf2-cloud-server:latest", "touch /tmp/image-ready" ].freeze

  sig { returns(String) }
  attr_reader :server_id, :ip

  sig { params(provider: CloudProvider::Base, location: String).returns(CloudSnapshotVm) }
  def self.create(provider, location)
    host_key = OpenSSL::PKey::RSA.new(CloudServer::SSH_KEY_BITS)
    server_id, ip = provider.create_snapshot_server(location, PinnedHostKeyVerifier.cloud_config(host_key, runcmd: SETUP_COMMANDS))
    new(server_id, ip, PinnedHostKeyVerifier.public_key(host_key))
  end

  sig { params(server_id: String, ip: String, host_key: String).void }
  def initialize(server_id, ip, host_key)
    @server_id = server_id
    @ip = ip
    @host_key = host_key
  end

  sig { returns(T::Boolean) }
  def image_ready?
    exec("test -f /tmp/image-ready && echo READY").to_s.strip == "READY"
  end

  # nil while the VM is unreachable or not yet presenting our host key.
  sig { params(command: String).returns(T.nilable(String)) }
  def exec(command)
    Net::SSH.start(ip, "root",
      key_data: CloudServer.ssh_private_keys,
      keys_only: true,
      non_interactive: true,
      verify_host_key: PinnedHostKeyVerifier.new(@host_key),
      host_key: PinnedHostKeyVerifier::RSA_ALGORITHMS,
      timeout: 5,
      config: false) { |ssh| ssh.exec!(command) }
  rescue Net::SSH::Exception, SystemCallError, SocketError, IOError, Timeout::Error => e
    Rails.logger.info "CloudSnapshotVm: #{ip} not reachable yet: #{e.class}: #{e.message}"
    nil
  end
end
