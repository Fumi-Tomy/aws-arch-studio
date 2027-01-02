require "socket"

# 本番環境（Kubernetes）または RAILS_JSON_LOGS=true 指定時に、
# Rails API モードのアクセスログを 1リクエスト＝1行 の JSON 構造化ログに変換する
Rails.application.configure do
  next unless Rails.env.production? || ENV["RAILS_JSON_LOGS"] == "true"

  hostname = Socket.gethostname

  config.lograge.enabled = true
  # APIモードでは ActionController::API が基底クラスになるため明示指定が必須！
  config.lograge.base_controller_class = "ActionController::API"
  config.lograge.formatter = Lograge::Formatters::Json.new

  # K8s 死活監視（/up）や Prometheus スクレイプ（/metrics）でログが埋まらないよう除外
  config.lograge.ignore_actions = [
    "Rails::HealthController#show",
    "MetricsController#show"
  ]

  config.lograge.custom_options = lambda do |event|
    payload = event.payload
    status = payload[:status].to_i
    has_error = status >= 500 || payload[:exception].present?

    {
      timestamp: Time.current.utc.iso8601(3),
      level: has_error ? "ERROR" : "INFO",
      service: "cfn-generator",
      host: hostname,
      request_id: payload[:request_id],
      remote_ip: payload[:remote_ip],
      architecture_name: payload[:architecture_name],
      guardrail_passed: payload[:guardrail_passed],
      fault_injected: payload[:fault_injected],
      error_message: payload[:error_message],
      exception: payload[:exception]&.first,
      exception_message: payload[:exception]&.last
    }.compact
  end
end
