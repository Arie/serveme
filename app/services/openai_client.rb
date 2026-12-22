# typed: true

require "openai"

class OpenaiClient
  extend T::Sig

  PROVIDERS = {
    openai: {
      uri_base: "https://api.openai.com/",
      default_model: "gpt-6.1-terra",
      # Chat Completions rejects function tools while reasoning is on
      reasoning_effort: "none"
    },
    deepseek: {
      uri_base: "https://api.deepseek.com/v1/",
      default_model: "deepseek-chat"
    },
    gemini: {
      uri_base: "https://generativelanguage.googleapis.com/v1beta/openai/",
      default_model: "gemini-2.5-flash-preview-04-17"
    }
  }

  sig { returns(Symbol) }
  def self.provider
    Rails.application.credentials.dig(:ai_provider)&.to_sym || :openai
  end

  sig { returns(::OpenAI::Client) }
  def self.instance
    @instance ||= ::OpenAI::Client.new(
      access_token: Rails.application.credentials.dig(provider, :api_key),
      uri_base: PROVIDERS.dig(provider, :uri_base),
      request_timeout: 30,
      log_errors: true
    )
  end

  sig { params(parameters: T::Hash[Symbol, T.untyped]).returns(T::Hash[String, T.untyped]) }
  def self.chat(parameters)
    unless parameters[:model]
      defaults = { model: PROVIDERS.dig(provider, :default_model), reasoning_effort: PROVIDERS.dig(provider, :reasoning_effort) }.compact
      parameters = defaults.merge(parameters)
    end
    instance.chat(parameters: parameters)
  end
end
