# typed: false
# frozen_string_literal: true

require "spec_helper"

describe "visitor language", type: :request do
  include Devise::Test::IntegrationHelpers

  define_method(:page_language) do
    response.body[/<html lang="([^"]+)"|<html lang='([^']+)'/] && (Regexp.last_match(1) || Regexp.last_match(2))
  end

  it "uses the region's default without an Accept-Language header" do
    get "/faq"
    expect(page_language).to eq("en")
  end

  it "follows the browser's language" do
    get "/faq", headers: { "Accept-Language" => "fr-FR,de-AT;q=0.8,en;q=0.5" }
    expect(page_language).to eq("de")
  end

  it "prefers the language with the highest weight" do
    get "/faq", headers: { "Accept-Language" => "de;q=0.3,en-GB;q=0.9" }
    expect(page_language).to eq("en")
  end

  it "ignores a malformed header" do
    get "/faq", headers: { "Accept-Language" => ";;,,q=,*;q=x" }
    expect(page_language).to eq("en")
  end

  it "remembers a visitor's choice over the browser's language" do
    put "/locale", params: { locale: "de" }
    get "/faq", headers: { "Accept-Language" => "en" }
    expect(page_language).to eq("de")
  end

  it "ignores an unknown language" do
    put "/locale", params: { locale: "xx" }
    expect(response).to redirect_to(root_path)
    expect(cookies[:locale]).to be_blank
  end

  it "prefers the setting of a signed in user" do
    user = create(:user, locale: "de")
    sign_in user
    get "/faq", headers: { "Accept-Language" => "en" }
    expect(page_language).to eq("de")
  end

  it "only gives translated pages the live dictionary" do
    get "/faq"
    expect(response.body).not_to include("&quot;live&quot;:")
    get "/faq", headers: { "Accept-Language" => "de" }
    expect(response.body).to include("&quot;live&quot;:")
  end

  it "asks for reviewers on a translated home page in both designs" do
    [ nil, "true" ].each do |v2|
      cookies[:ui_v2] = v2
      get "/", headers: { "Accept-Language" => "de" }
      expect(response.body).to include("automatisch übersetzt")
      get "/", headers: { "Accept-Language" => "en" }
      expect(response.body).not_to include("translated automatically")
    end
  end
end
