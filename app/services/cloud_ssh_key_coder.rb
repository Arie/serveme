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
    @encryptor ||= ActiveSupport::MessageEncryptor.new(key(Rails.application.secret_key_base)).tap do |encryptor|
      previous = Rails.application.credentials[:secret_key_base_previous]
      encryptor.rotate(key(previous)) if previous.present?
    end
  end

  sig { params(secret: String).returns(String) }
  def self.key(secret)
    ActiveSupport::KeyGenerator.new(secret, iterations: 1000).generate_key("cloud ssh key", 32)
  end
end
