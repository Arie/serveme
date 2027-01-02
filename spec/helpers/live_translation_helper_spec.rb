# typed: false
# frozen_string_literal: true

require "spec_helper"

describe LiveTranslationHelper, type: :helper do
  describe "#live_t" do
    it "wraps the text in a span the browser can translate" do
      span = Nokogiri::HTML.fragment(helper.live_t("reservation_page.zip_preparing", progress: 42)).at("span")

      expect(span.text).to eq("Preparing... 42%")
      expect(span["data-i18n"]).to eq("reservation_page.zip_preparing")
      expect(JSON.parse(span["data-i18n-values"])).to eq("progress" => 42)
    end

    it "leaves out the values when there are none" do
      expect(helper.live_t("reservation_page.edit")).to eq('<span data-i18n="reservation_page.edit">Edit</span>')
    end

    it "escapes the values" do
      html = helper.live_t("reservation_statuses.map_loaded", map: "<b>")

      expect(html).to include("&quot;&lt;b&gt;&quot;")
      expect(html).not_to include("<b>")
    end
  end

  describe "#live_attributes" do
    it "maps attributes to their keys" do
      expect(helper.live_attributes(title: "reservation_page.edit_title")).to eq(i18n_attributes: '{"title":"reservation_page.edit_title"}')
    end

    it "includes the values" do
      data = helper.live_attributes({ count: 2 }, "data-confirm": "reservation_page.end_confirm_players")
      expect(data[:i18n_attribute_values]).to eq('{"count":2}')
    end
  end

  describe "#live_reservation_status" do
    it "recognises a stored status and its values" do
      span = Nokogiri::HTML.fragment(helper.live_reservation_status("Uploaded map cp_badlands to server")).at("span")

      expect(span.text).to eq("Uploaded map cp_badlands to server")
      expect(span["data-i18n"]).to eq("reservation_statuses.uploaded_map")
      expect(JSON.parse(span["data-i18n-values"])).to eq("map" => "cp_badlands")
    end

    it "returns an unknown status as is" do
      expect(helper.live_reservation_status("<i>Something new</i>")).to eq("<i>Something new</i>")
    end
  end
end
