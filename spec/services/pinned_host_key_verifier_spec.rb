# typed: false
# frozen_string_literal: true

require "spec_helper"

describe PinnedHostKeyVerifier do
  let(:host_key) { OpenSSL::PKey::RSA.new(1024) }
  let(:verifier) { described_class.new("ssh-rsa #{[ host_key.to_blob ].pack('m0')}") }

  it "accepts the pinned key" do
    expect(verifier.verify(key: host_key, fingerprint: "fp")).to be true
  end

  it "rejects any other key" do
    expect { verifier.verify(key: OpenSSL::PKey::RSA.new(1024), fingerprint: "fp") }.to raise_error(Net::SSH::HostKeyMismatch)
  end

  it "leaves the signature check to net-ssh" do
    expect(verifier.verify_signature { :checked }).to eq(:checked)
  end
end
