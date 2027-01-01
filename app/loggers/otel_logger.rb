# typed: true
# frozen_string_literal: true

require "opentelemetry-logs-sdk"
require "opentelemetry/exporter/otlp_logs"

# Sends structured logs to OpenTelemetry/SigNoz in three ways:
# 1. HTTP request logs via ActiveSupport::Notifications (controller actions with rich attributes)
# 2. Requests rejected by Rack::Attack, which never reach a controller
# 3. Rails.logger output via BroadcastLogger (application-level info/warn/error messages)
#
# Lograge lines are skipped in the broadcast to avoid duplication with the request subscriber.
class OtelLogger
  extend T::Sig

  SEVERITY_MAP = {
    "DEBUG" => "DEBUG",
    "INFO" => "INFO",
    "WARN" => "WARN",
    "ERROR" => "ERROR",
    "FATAL" => "FATAL",
    "UNKNOWN" => "ERROR"
  }.freeze

  # Pattern to detect lograge-formatted lines (already handled by the request subscriber)
  # Matches both regular requests (method=GET) and ActionCable (method= path=)
  LOGRAGE_PATTERN = /\Amethod=\S* path=/

  BLOCKED_STATUSES = T.let({ "throttle" => 429, "blocklist" => 403 }.freeze, T::Hash[String, Integer])

  sig { void }
  def self.setup!
    resource = OpenTelemetry::SDK::Resources::Resource.create(
      "service.name" => ENV["OTEL_SERVICE_NAME"]
    )
    logger_provider = OpenTelemetry::SDK::Logs::LoggerProvider.new(resource: resource)

    processor = OpenTelemetry::SDK::Logs::Export::BatchLogRecordProcessor.new(
      OpenTelemetry::Exporter::OTLP::Logs::LogsExporter.new(
        endpoint: "#{ENV['OTEL_EXPORTER_OTLP_ENDPOINT']}/v1/logs"
      )
    )

    logger_provider.add_log_record_processor(processor)
    otel_logger = logger_provider.logger(name: Rails.application.class.module_parent_name)

    at_exit { logger_provider.shutdown }

    setup_request_subscriber(otel_logger)
    setup_blocked_request_subscriber(otel_logger)
    setup_rails_logger_broadcast(otel_logger)
  end

  # Pulls trace context + Sidekiq job context from the current thread so every
  # OTel log record can be correlated to its trace (and, for jobs, to its jid).
  sig { returns(T::Hash[String, T.untyped]) }
  def self.correlation_attributes
    attrs = {}

    span_context = OpenTelemetry::Trace.current_span.context
    if span_context.valid?
      attrs["trace.trace_id"] = span_context.hex_trace_id
      attrs["trace.span_id"] = span_context.hex_span_id
    end

    if defined?(Sidekiq::Context)
      ctx = Sidekiq::Context.current
      unless ctx.empty?
        attrs["sidekiq.jid"] = ctx[:jid] if ctx[:jid]
        attrs["sidekiq.worker"] = ctx[:class] if ctx[:class]
      end
    end

    attrs
  end

  sig { params(otel_logger: T.untyped).void }
  def self.setup_request_subscriber(otel_logger)
    ActiveSupport::Notifications.subscribe("process_action.action_controller") do |*args|
      event = ActiveSupport::Notifications::Event.new(*args)
      payload = event.payload

      attributes = {
        "http.method" => payload[:method],
        "http.path" => payload[:path],
        "http.status_code" => payload[:status],
        "http.controller" => payload[:controller],
        "http.action" => payload[:action],
        "http.format" => payload[:format]&.to_s,
        "http.duration_ms" => event.duration.round(2),
        "http.view_runtime_ms" => payload[:view_runtime]&.round(2),
        "http.db_runtime_ms" => payload[:db_runtime]&.round(2),
        "http.allocations" => payload[:allocations],
        "http.request_id" => payload[:request_id],
        "user.id" => payload[:user_id],
        "user.ip" => payload[:ip]
      }.compact.merge(correlation_attributes)

      body = "#{payload[:method]} #{payload[:path]} - #{payload[:status]} (#{event.duration.round(2)}ms)"

      otel_logger.on_emit(
        timestamp: Time.now,
        severity_text: payload[:status].to_i >= 400 ? "ERROR" : "INFO",
        body: body,
        attributes: attributes
      )
    end
  end

  sig { params(otel_logger: T.untyped).returns(T.untyped) }
  def self.setup_blocked_request_subscriber(otel_logger)
    ActiveSupport::Notifications.subscribe(/\A(throttle|blocklist)\.rack_attack\z/) do |name, _start, _finish, _id, payload|
      request = payload[:request]
      status = BLOCKED_STATUSES.fetch(name.delete_suffix(".rack_attack"))
      path = utf8(ActionDispatch::Request.new(request.env).filtered_path)

      otel_logger.on_emit(
        timestamp: Time.now,
        severity_text: "WARN",
        body: "Blocked #{request.request_method} #{path} - #{status} (#{request.env['rack.attack.matched']})",
        attributes: {
          "http.method" => request.request_method,
          "http.path" => path,
          "http.status_code" => status,
          "user.ip" => request.remote_ip,
          "user_agent.original" => utf8(request.user_agent),
          "rack_attack.rule" => request.env["rack.attack.matched"]
        }.compact.merge(correlation_attributes)
      )
    end
  end

  # Rack headers are binary, and the exporter drops attribute values that are not valid UTF-8.
  sig { params(value: T.nilable(String)).returns(T.nilable(String)) }
  def self.utf8(value)
    value&.dup&.force_encoding(Encoding::UTF_8)&.scrub
  end

  sig { params(otel_logger: T.untyped).void }
  def self.setup_rails_logger_broadcast(otel_logger)
    broadcast = OtelBroadcastLogger.new(otel_logger)
    T.unsafe(Rails.logger).broadcast_to(broadcast)
  end

  # A minimal Logger that forwards messages to the OpenTelemetry log exporter.
  # Used as a broadcast target for Rails.logger.
  class OtelBroadcastLogger < ::Logger
    extend T::Sig

    sig { params(otel_logger: T.untyped).void }
    def initialize(otel_logger)
      super(nil)
      @otel_logger = otel_logger
    end

    sig { params(severity: T.untyped, message: T.untyped, progname: T.untyped, block: T.untyped).returns(T::Boolean) }
    def add(severity, message = nil, progname = nil, &block)
      return true if severity < ::Logger::INFO

      message = yield if message.nil? && block_given?
      message ||= progname

      return true if message.nil?

      body = message.to_s.strip
      return true if body.empty?
      return true if body.match?(LOGRAGE_PATTERN)

      severity_text = SEVERITY_MAP[SEV_LABEL[severity] || "UNKNOWN"] || "INFO"

      @otel_logger.on_emit(
        timestamp: Time.now,
        severity_text: severity_text,
        body: body,
        attributes: OtelLogger.correlation_attributes
      )

      true
    end
  end
end
