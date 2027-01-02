require "socket"

# 本番環境（Kubernetes）または RAILS_JSON_LOGS=true 指定時に、
# Rails 標準の複数行アクセスログを 1リクエスト＝1行 の JSON 構造化ログに変換する
Rails.application.configure do
  next unless Rails.env.production? || ENV["RAILS_JSON_LOGS"] == "true"

  hostname = Socket.gethostname

  config.lograge.enabled = true
  config.lograge.formatter = Lograge::Formatters::Json.new

  # K8s 死活監視（/up）や Prometheus スクレイプ（/metrics）でログが埋まらないよう除外
  config.lograge.ignore_actions = [
    "Rails::HealthController#show",
    "MetricsController#show"
  ]

  config.lograge.custom_options = lambda do |event|
    payload = event.payload
    status = payload[:status].to_i
    has_error = status >= 500 || payload[:exception].present? || payload[:upstream_error].present?

    {
      timestamp: Time.current.utc.iso8601(3),
      level: has_error ? "ERROR" : "INFO",
      service: "studio-web",
      host: hostname,
      request_id: payload[:request_id],
      remote_ip: payload[:remote_ip],
      preset_key: payload[:preset_key],
      guardrail_passed: payload[:guardrail_passed],
      upstream_error: payload[:upstream_error],
      exception: payload[:exception]&.first,
      exception_message: payload[:exception]&.last
    }.compact
  end
end
