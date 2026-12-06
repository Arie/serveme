# typed: true
# frozen_string_literal: true

class PinnedHostKeyVerifier
  extend T::Sig

  RSA_PUBLIC_KEY = %r{\Assh-rsa [A-Za-z0-9+/]+=*\z}
  RSA_ALGORITHMS = %w[rsa-sha2-512 rsa-sha2-256].freeze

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
