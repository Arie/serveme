# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Content security policy", type: :request do
  define_method(:directives) do
    response.headers["Content-Security-Policy"].split("; ").to_h { |directive| directive.split(" ", 2) }
  end

  define_method(:nonce) do
    directives["script-src"][/'nonce-([^']+)'/, 1]
  end

  it "enforces a policy without inline scripts" do
    get root_path

    expect(response.headers).not_to include("Content-Security-Policy-Report-Only")
    expect(directives).to include(
      "default-src" => "'none'",
      "style-src-attr" => "'unsafe-inline'",
      "frame-ancestors" => "'self'",
      "base-uri" => "'none'",
      "object-src" => "'none'"
    )
    expect(directives["script-src"]).to start_with("'self' https://js.stripe.com")
    expect(directives["script-src"]).not_to include("unsafe")
    expect(directives["style-src"]).to include("'nonce-#{nonce}'")
    expect(directives["connect-src"]).to include("wss:", "https://api.stripe.com")
    expect(directives["form-action"]).to include("https://steamcommunity.com", "https://*.paypal.com")
  end

  it "puts the nonce on inline scripts and in the meta tag Turbo reads" do
    get root_path

    page = Nokogiri::HTML(response.body)
    expect(page.css("script:not([src])").map { |script| script["nonce"] }.uniq).to eq([ nonce ])
    expect(page.at_css("meta[name=csp-nonce]")["content"]).to eq(nonce)
  end

  it "uses a new nonce for every page load" do
    get root_path
    first_nonce = nonce
    get root_path

    expect(nonce).not_to eq(first_nonce)
  end

  it "keeps the nonce of the current document for Turbo visits" do
    turbo_nonce = SecureRandom.base64(16)
    get root_path, headers: { "X-Turbo-Nonce" => turbo_nonce }

    expect(nonce).to eq(turbo_nonce)
  end

  it "ignores a malformed Turbo nonce" do
    get root_path, headers: { "X-Turbo-Nonce" => "x'; script-src *" }

    expect(nonce).to match(%r{\A[A-Za-z0-9+/]{22}==\z})
  end

  it "leaves Swagger UI with only its own policy" do
    get "/api-docs/index.html"

    policies = response.headers.to_h.select { |name, _| name.casecmp?("content-security-policy") }.values
    expect(policies).to contain_exactly(a_string_including("script-src 'self' 'unsafe-inline'"))
  end
end
