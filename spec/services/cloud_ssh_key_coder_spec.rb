# typed: false
# frozen_string_literal: true

require "spec_helper"

describe CloudSshKeyCoder do
  before { described_class.instance_variable_set(:@encryptor, nil) }
  after { described_class.instance_variable_set(:@encryptor, nil) }

  it "reads back what it wrote" do
    expect(described_class.load(described_class.dump("pem"))).to eq("pem")
  end

  it "reads values written under the Rails key generator" do
    old = ActiveSupport::MessageEncryptor.new(Rails.application.key_generator.generate_key("cloud ssh key", 32))
    expect(described_class.load(old.encrypt_and_sign("pem"))).to eq("pem")
  end

  it "reads values written under the previous secret key base" do
    previous = SecureRandom.hex(64)
    allow(Rails.application.credentials).to receive(:[]).and_call_original
    allow(Rails.application.credentials).to receive(:[]).with(:secret_key_base_previous).and_return(previous)
    written = ActiveSupport::MessageEncryptor.new(described_class.key(previous)).encrypt_and_sign("pem")
    expect(described_class.load(written)).to eq("pem")
  end

  it "refuses values written under an unknown secret" do
    written = ActiveSupport::MessageEncryptor.new(described_class.key(SecureRandom.hex(64))).encrypt_and_sign("pem")
    expect { described_class.load(written) }.to raise_error(ActiveSupport::MessageEncryptor::InvalidMessage)
  end
end
