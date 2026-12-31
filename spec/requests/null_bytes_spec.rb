# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Null bytes in parameters", type: :request do
  it "rejects one in the query string" do
    get "/api/users/123?api_key=a%00b"

    expect(response).to have_http_status(:bad_request)
  end

  it "rejects one in a form" do
    post "/api/reservations", params: "api_key=a%00b", headers: { "CONTENT_TYPE" => "application/x-www-form-urlencoded" }

    expect(response).to have_http_status(:bad_request)
  end

  it "rejects one in a multipart form" do
    body = "--x\r\nContent-Disposition: form-data; name=\"api_key\"\r\n\r\na\0b\r\n--x--\r\n"
    post "/api/reservations", params: body, headers: { "CONTENT_TYPE" => "multipart/form-data; boundary=x" }

    expect(response).to have_http_status(:bad_request)
  end

  it "rejects an escaped one nested in JSON" do
    post "/api/reservations", params: '{"reservation":{"tags":["a\u0000b"]}}', headers: { "CONTENT_TYPE" => "application/json" }

    expect(response).to have_http_status(:bad_request)
  end

  it "rejects one in the path" do
    get "/api/users/12%003"

    expect(response).to have_http_status(:bad_request)
  end

  it "leaves other parameters alone" do
    get "/api/users/123?api_key=unknown"

    expect(response).to have_http_status(:unauthorized)
  end

  it "leaves parameters that don't parse to Rails" do
    app = ->(_env) { [ 200, {}, [] ] }
    env = Rack::MockRequest.env_for("/api/reservations", method: "POST", input: '{"a', "CONTENT_TYPE" => "application/json")

    expect(RejectNullBytes.new(app).call(env).first).to eq(200)
  end
end
