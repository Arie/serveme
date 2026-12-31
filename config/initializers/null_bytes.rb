# typed: true
# frozen_string_literal: true

# Postgres can't store a null byte, so one in a query ends in a 500. A middleware and not a
# before_action, because lograge looks up the API user even after a before_action halts.
# Rack::UTF8Sanitizer's sanitize_null_bytes misses multipart forms and JSON escapes.
class RejectNullBytes
  def initialize(app)
    @app = app
  end

  def call(env)
    return [ 400, { "content-type" => "text/plain" }, [ "Bad Request" ] ] if null_byte?(ActionDispatch::Request.new(env))

    @app.call(env)
  end

  private

  def null_byte?(request)
    request.path_info.include?("%00") || contains?(request.query_parameters) || contains?(request.request_parameters)
  rescue ActionController::BadRequest, ActionDispatch::Http::Parameters::ParseError, Mime::Type::InvalidMimeType
    false # Rails answers parameters that don't parse
  end

  def contains?(value)
    case value
    when String then value.include?("\0")
    when Array then value.any? { |item| contains?(item) }
    when Hash then value.any? { |key, item| contains?(key) || contains?(item) }
    else false
    end
  end
end

Rails.application.config.middleware.use RejectNullBytes
