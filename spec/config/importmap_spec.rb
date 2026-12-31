# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe "config/importmap.rb" do
  # Renovate only bumps the version comment, not the vendored file.
  it "has the pinned version of every vendored package" do
    pins = Rails.root.join("config/importmap.rb").read.scan(/^pin "([^"]+)".*# @(\S+)$/)
    expect(pins).not_to be_empty

    pins.each do |name, version|
      file = Rails.root.join("vendor/javascript/#{name.gsub('/', '--')}.js")
      expect(file.readlines.first).to include("#{name}@#{version} downloaded from"), "run script/repin_javascript"
    end
  end

  it "allows exactly the styles globe.gl injects" do
    source = Rails.root.join("vendor/javascript/globe.gl.js").read
    styles = source.scan(/createTextNode\(\w+\)\)\}\}\(("(?:[^"\\]|\\.)*")/).map { |(literal)| JSON.parse(literal) }
    expect(styles.size).to eq(source.scan('createElement("style")').size)

    # globe.gl adds each style element while it is still empty.
    hashes = [ "", *styles ].map { |style| "'sha256-#{Digest::SHA256.base64digest(style)}'" }
    allowed = Rails.application.config.content_security_policy.directives["style-src"].grep(/sha256/)
    expect(allowed).to match_array(hashes)
  end

  it "maps the relative imports of the vendored packages" do
    imports = Rails.root.glob("vendor/javascript/*.js").flat_map { |file| file.read.scan(%r{(?:from|import)\s*"\.{1,2}(/[^"]+)"}) }.flatten

    expect(Rails.application.importmap.packages.keys).to include(*imports)
  end
end
