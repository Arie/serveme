# typed: true
# frozen_string_literal: true

module CloudSshKeyCoder
  extend T::Sig

  sig { params(pem: T.nilable(String)).returns(T.nilable(String)) }
  def self.dump(pem)
    pem.presence && encryptor.encrypt_and_sign(pem)
  end

  sig { params(value: T.nilable(String)).returns(T.nilable(String)) }
  def self.load(value)
    value.presence && encryptor.decrypt_and_verify(value)
  end

  sig { returns(ActiveSupport::MessageEncryptor) }
  def self.encryptor
    @encryptor ||= ActiveSupport::MessageEncryptor.new(Rails.application.key_generator.generate_key("cloud ssh key", 32))
  end
end
