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

  describe ".cloud_config" do
    it "installs the host key" do
      config = YAML.safe_load(described_class.cloud_config(host_key).delete_prefix("#cloud-config\n"))

      expect(config).to eq(
        "ssh_deletekeys" => true,
        "ssh_keys" => { "rsa_private" => host_key.to_pem, "rsa_public" => described_class.public_key(host_key) }
      )
    end

    it "adds commands to run on first boot" do
      config = described_class.cloud_config(host_key, runcmd: [ "touch /tmp/done" ])

      expect(config).to start_with("#cloud-config\n")
      expect(YAML.safe_load(config)["runcmd"]).to eq([ "touch /tmp/done" ])
    end
  end
end
