# typed: false
# frozen_string_literal: true

require "spec_helper"
require Rails.root.join("app/loggers/otel_logger")

describe OtelLogger::OtelBroadcastLogger do
  let(:otel_logger) { double("otel_logger", on_emit: nil) }
  let(:broadcast) { described_class.new(otel_logger) }

  it "forwards info messages with empty attributes when no trace/job context" do
    allow(OpenTelemetry::Trace).to receive(:current_span).and_return(
      OpenTelemetry::Trace::Span::INVALID
    )

    broadcast.add(::Logger::INFO, "hello")

    expect(otel_logger).to have_received(:on_emit).with(
      hash_including(severity_text: "INFO", body: "hello", attributes: {})
    )
  end

  it "tags messages with trace_id/span_id when an OTel span is active" do
    span_context = instance_double(
      OpenTelemetry::Trace::SpanContext,
      valid?: true,
      hex_trace_id: "a" * 32,
      hex_span_id: "b" * 16
    )
    span = instance_double(OpenTelemetry::Trace::Span, context: span_context)
    allow(OpenTelemetry::Trace).to receive(:current_span).and_return(span)

    broadcast.add(::Logger::INFO, "hello")

    expect(otel_logger).to have_received(:on_emit).with(
      hash_including(
        attributes: hash_including(
          "trace.trace_id" => "a" * 32,
          "trace.span_id" => "b" * 16
        )
      )
    )
  end

  it "tags messages with sidekiq jid/worker when running in a job" do
    allow(OpenTelemetry::Trace).to receive(:current_span).and_return(
      OpenTelemetry::Trace::Span::INVALID
    )

    Sidekiq::Context.with(class: "SomeWorker", jid: "abc123") do
      broadcast.add(::Logger::INFO, "job said hi")
    end

    expect(otel_logger).to have_received(:on_emit).with(
      hash_including(
        attributes: hash_including(
          "sidekiq.jid" => "abc123",
          "sidekiq.worker" => "SomeWorker"
        )
      )
    )
  end

  it "skips lograge-formatted broadcast messages" do
    broadcast.add(::Logger::INFO, "method=GET path=/foo status=200")

    expect(otel_logger).not_to have_received(:on_emit)
  end

  it "skips DEBUG messages" do
    broadcast.add(::Logger::DEBUG, "noise")

    expect(otel_logger).not_to have_received(:on_emit)
  end
end

describe OtelLogger do
  describe ".setup_blocked_request_subscriber" do
    let(:otel_logger) { double("otel_logger", on_emit: nil) }
    let(:env) do
      Rack::MockRequest.env_for(
        "/reservations/1/motd?password=hunter2",
        "REMOTE_ADDR" => "172.70.46.207",
        "HTTP_X_FORWARDED_FOR" => "203.0.113.7",
        "HTTP_USER_AGENT" => "scanner\xFF".b
      )
    end

    before do
      env["action_dispatch.parameter_filter"] = [ :password ]
      ActionDispatch::RemoteIp.new(->(_env) { }, true, Rails.application.config.action_dispatch.trusted_proxies).call(env)
      @subscriber = described_class.setup_blocked_request_subscriber(otel_logger)
    end

    after { ActiveSupport::Notifications.unsubscribe(@subscriber) }

    it "logs throttled requests with the client IP behind Cloudflare" do
      Rack::Attack::Throttle.new("req/ip", limit: 0, period: 60, &:remote_ip).matched_by?(Rack::Attack::Request.new(env))

      expect(otel_logger).to have_received(:on_emit).once.with(
        hash_including(
          severity_text: "WARN",
          body: "Blocked GET /reservations/1/motd?password=[FILTERED] - 429 (req/ip)",
          attributes: hash_including(
            "http.status_code" => 429,
            "http.path" => "/reservations/1/motd?password=[FILTERED]",
            "user.ip" => "203.0.113.7",
            "user_agent.original" => "scanner\uFFFD",
            "rack_attack.rule" => "req/ip"
          )
        )
      )
    end

    it "logs blocklisted requests as 403" do
      Rack::Attack::Blocklist.new("scanner probes") { true }.matched_by?(Rack::Attack::Request.new(env))

      expect(otel_logger).to have_received(:on_emit).once.with(
        hash_including(attributes: hash_including("http.status_code" => 403, "rack_attack.rule" => "scanner probes"))
      )
    end

    it "ignores safelisted requests" do
      Rack::Attack::Safelist.new("server-monitoring") { true }.matched_by?(Rack::Attack::Request.new(env))

      expect(otel_logger).not_to have_received(:on_emit)
    end
  end
end
