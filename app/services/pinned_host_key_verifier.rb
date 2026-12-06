# typed: true
# frozen_string_literal: true

class PinnedHostKeyVerifier
  extend T::Sig

  RSA_PUBLIC_KEY = %r{\Assh-rsa [A-Za-z0-9+/]+=*\z}
  RSA_ALGORITHMS = %w[rsa-sha2-512 rsa-sha2-256].freeze

  sig { params(host_key: OpenSSL::PKey::RSA).returns(String) }
  def self.public_key(host_key)
    "ssh-rsa #{[ host_key.to_blob ].pack('m0')}"
  end

  # User data that makes a new VM present host_key from its first boot.
  sig { params(host_key: OpenSSL::PKey::RSA, runcmd: T::Array[String]).returns(String) }
  def self.cloud_config(host_key, runcmd: [])
    config = {
      "ssh_deletekeys" => true,
      "ssh_keys" => { "rsa_private" => host_key.to_pem, "rsa_public" => public_key(host_key) }
    }
    config["runcmd"] = runcmd if runcmd.any?
    "#cloud-config\n" + config.to_yaml.delete_prefix("---\n")
  end

  sig { params(public_key: String).void }
  def initialize(public_key)
    @type, @blob = public_key.split(" ", 2)
  end

  sig { params(arguments: T::Hash[Symbol, T.untyped]).returns(T::Boolean) }
  def verify(arguments)
    key = arguments[:key]
    return true if key.ssh_type == @type && [ key.to_blob ].pack("m0") == @blob

    raise Net::SSH::HostKeyMismatch, "fingerprint #{arguments[:fingerprint]} does not match the pinned host key"
  end

  sig { params(block: T.proc.returns(T.untyped)).returns(T.untyped) }
  def verify_signature(&block)
    yield
  end
end
