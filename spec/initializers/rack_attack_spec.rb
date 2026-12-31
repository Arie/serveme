# typed: false
# frozen_string_literal: true

require "spec_helper"

describe Rack::Attack do
  before { Rails.cache.clear }

  it "bans an ip after repeated motd password failures" do
    9.times { described_class.motd_password_failed!("1.2.3.4") }
    expect(described_class.motd_banned?("1.2.3.4")).to be false

    described_class.motd_password_failed!("1.2.3.4")
    expect(described_class.motd_banned?("1.2.3.4")).to be true
    expect(described_class.motd_banned?("5.6.7.8")).to be false
  end

  it "uses the client ip behind Cloudflare" do
    inner = ->(env) { [ 200, {}, [ Rack::Attack::Request.new(env).remote_ip ] ] }
    app = ActionDispatch::RemoteIp.new(inner, true, Rails.application.config.action_dispatch.trusted_proxies)
    env = Rack::MockRequest.env_for("/", "REMOTE_ADDR" => "172.18.0.5", "HTTP_X_FORWARDED_FOR" => "83.175.190.98, 172.69.194.140")
    expect(app.call(env)[2].first).to eq("83.175.190.98")
  end

  describe "PROBE_PATH" do
    it "matches scanner probes" do
      %w[
        /index.php /old/shell.PHP7 /xmlrpc.php/x /login.aspx /default.asp /admin.jsp /cgi-bin/test.cgi
        /.env /.env.production /app/.git/config /.aws/credentials
        /wp-login /blog/wp-includes/wlwmanifest.xml /vendor/phpunit /actuator/health
      ].each { |path| expect(path).to match(described_class::PROBE_PATH) }
    end

    it "leaves the app's own paths alone" do
      paths = Rails.application.routes.routes.map { |route| route.path.spec.to_s.delete_suffix("(.:format)") }
      paths += Rails.public_path.glob("**/*", File::FNM_DOTMATCH).select(&:file?).map { |file| "/#{file.relative_path_from(Rails.public_path)}" }
      paths -= [ "/assets/.sprockets-manifest.json" ]
      paths += %w[/player_statistics/ip/1.2.3.4 /uploads/123-456.zip /api/reservations/1.json /.well-known/security.txt]

      expect(paths.grep(described_class::PROBE_PATH)).to be_empty
    end
  end
end
