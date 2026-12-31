# typed: false
# frozen_string_literal: true

# Turbo visits keep the policy of the page they started from, so every page
# gets the same policy instead of adding third parties per controller.
Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :none
    policy.script_src :self, "https://js.stripe.com", "https://*.js.stripe.com"
    # The hashes are the styles globe.gl injects.
    policy.style_src :self,
                     "'sha256-47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU='",
                     "'sha256-GRFgt45UbKYCV14/Fqy6H9EB3zlAwSnH4xbsYt03Q6M='",
                     "'sha256-9xjtvxMT1ApHlgn9ohbh2FNfvK5Tqtzy94BjfXBeMSY='",
                     "'sha256-yfc2FhpkFR0EAy3T+zDsaAFGXSP9B3ELNvaJKDzNhkk='"
    policy.style_src_attr :unsafe_inline
    policy.font_src :self
    policy.img_src :self, :data, "https://*.steamstatic.com", "https://www.paypalobjects.com", "https://*.stripe.com"
    policy.connect_src(*[
      :self,
      # Pings go to every game server's own hostname.
      "wss:",
      ("ws:" if LAN_MODE),
      "https://api.stripe.com",
      # The player globe combines all regions.
      "https://serveme.tf",
      "https://*.serveme.tf",
      # Map uploads are PUT straight to the bucket.
      "https://*.r2.cloudflarestorage.com"
    ].compact)
    policy.frame_src "https://js.stripe.com", "https://*.js.stripe.com", "https://hooks.stripe.com", "https://www.youtube.com"
    # Includes the sites our forms redirect to.
    policy.form_action(*[ :self, "https://steamcommunity.com", "https://*.paypal.com", ENV["STVTF_URL"].presence ].compact)
    policy.frame_ancestors :self
    policy.base_uri :none
    policy.object_src :none

    sentry_dsn = Rails.application.credentials.dig(:sentry, :dsn)
    policy.report_uri "#{Sentry::DSN.new(sentry_dsn).csp_report_uri}&sentry_environment=production" if Rails.env.production? && sentry_dsn.present?
  end

  # A page fetched by Turbo runs under the policy of the current document, so
  # its inline scripts need that document's nonce.
  config.content_security_policy_nonce_generator = lambda do |request|
    turbo_nonce = request.headers["X-Turbo-Nonce"]
    turbo_nonce&.match?(%r{\A[A-Za-z0-9+/]{22}==\z}) ? turbo_nonce : SecureRandom.base64(16)
  end

  config.content_security_policy_nonce_directives = %w[script-src style-src]
end
