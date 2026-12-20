# typed: false
# frozen_string_literal: true

# The shared cloud key comes from tmp/ or the credentials, neither of which CI has
RSpec.configure do |config|
  shared_key = nil

  config.before do
    stub_const("CloudServer::SSH_KEY_BITS", 1024)
    allow_any_instance_of(CloudServer).to receive(:cloud_ssh_private_key_from_file) { shared_key ||= OpenSSL::PKey::RSA.new(2048).to_pem }
  end
end
