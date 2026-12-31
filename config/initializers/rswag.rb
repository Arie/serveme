# typed: true
# frozen_string_literal: true

Rswag::Ui.configure do |c|
  c.openapi_endpoint "/api-docs/v1/swagger.yaml", "serveme.tf API V1"
end

Rswag::Api.configure do |c|
  c.openapi_root = Rails.root.join("swagger").to_s
end

# Swagger UI sends its own content security policy. Rails doesn't recognise the
# capitalized header and would add ours to it.
class SkipContentSecurityPolicy
  def initialize(app)
    @app = app
  end

  def call(env)
    ActionDispatch::Request.new(env).content_security_policy = nil
    @app.call(env)
  end
end

T.unsafe(Rswag::Ui::Engine).middleware.use SkipContentSecurityPolicy
