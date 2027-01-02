# typed: false
# frozen_string_literal: true

require "spec_helper"

describe "Reviewing translations", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:reviewer) { create(:user, groups: [ Group.language_reviewer_group ]) }
  let(:text) { TranslationList.new("de").find(key) }
  let(:key) { TranslationList.new("de").in_section("faq").first.key }

  it "is only for language reviewers and admins" do
    sign_in create(:user)
    get translations_path
    expect(response).to redirect_to(root_path)

    sign_in create(:user, :admin)
    get translations_path
    expect(response).to have_http_status(:ok)
  end

  it "shows the English and German texts in both designs" do
    sign_in reviewer

    [ nil, "true" ].each do |v2|
      cookies[:ui_v2] = v2
      get translations_path(section: "faq")
      expect(response.body).to include(ERB::Util.html_escape(text.english), ERB::Util.html_escape(text.original))
    end
  end

  it "saves who changed a text and offers it as a download" do
    sign_in reviewer
    post translations_path, params: { language: "de", key: key, value: "Neuer Text" }

    expect(response.body).to include("Neuer Text", "Changed by #{reviewer.nickname}")
    get translations_path(language: "de", format: :csv)
    row = CSV.parse(response.body, headers: true).sole
    expect(row.to_h).to include("key" => key, "old" => text.original, "new" => "Neuer Text", "edited_by" => reviewer.nickname, "steam_id" => reviewer.uid)
  end

  it "keeps every edit and uses the latest" do
    sign_in reviewer
    post translations_path, params: { key: key, value: "Eins" }
    sign_in create(:user, :admin)
    post translations_path, params: { key: key, value: "Zwei" }

    expect(TranslationEdit.pluck(:value)).to eq(%w[Eins Zwei])
    expect(TranslationList.new("de").edited.map(&:value)).to eq([ "Zwei" ])
  end

  it "doesn't save an empty or unchanged text" do
    sign_in reviewer
    post translations_path, params: { key: key, value: " " }
    expect(response).to have_http_status(:unprocessable_content)
    post translations_path, params: { key: key, value: text.original }

    expect(TranslationEdit.count).to eq(0)
  end

  it "drops an edit from the list once the locale file has changed" do
    TranslationEdit.create!(user: reviewer, locale: "de", key: key, original: "Older text", value: "Neuer Text")

    expect(TranslationList.new("de").edited).to be_empty
  end
end
