require "prometheus/client"
require "prometheus/client/formats/text"

# studio-web の Prometheus メトリクス定義・記録用モジュール
# - RED メトリクス（リクエスト数・エラー数・応答時間ヒストグラム）
# - cfn-generator 呼び出しのクライアント側メトリクス（成功/失敗数・通信時間）
module AppMetrics
  DURATION_BUCKETS = [ 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0 ].freeze

  module_function

  def registry
    @registry ||= Prometheus::Client::Registry.new
  end

  def http_requests_total
    @http_requests_total ||= registry.counter(
      :http_requests_total,
      docstring: "Total number of HTTP requests processed by the Rails service",
      labels: [ :service, :method, :path, :status ]
    )
  end

  def http_request_duration_seconds
    @http_request_duration_seconds ||= registry.histogram(
      :http_request_duration_seconds,
      docstring: "HTTP request duration in seconds",
      labels: [ :service, :method, :path ],
      buckets: DURATION_BUCKETS
    )
  end

  def upstream_cfn_requests_total
    @upstream_cfn_requests_total ||= registry.counter(
      :studio_upstream_cfn_requests_total,
      docstring: "Total number of upstream HTTP calls from studio-web to cfn-generator",
      labels: [ :result ]
    )
  end

  def upstream_cfn_duration_seconds
    @upstream_cfn_duration_seconds ||= registry.histogram(
      :studio_upstream_cfn_duration_seconds,
      docstring: "Duration in seconds of upstream HTTP calls to cfn-generator",
      labels: [ :result ],
      buckets: DURATION_BUCKETS
    )
  end

  def record_http_request(method:, path:, status:, duration:)
    http_requests_total.increment(
      labels: { service: "studio-web", method: method, path: path, status: status.to_s }
    )
    http_request_duration_seconds.observe(
      duration,
      labels: { service: "studio-web", method: method, path: path }
    )
  end

  def record_upstream_call(result:, duration:)
    upstream_cfn_requests_total.increment(labels: { result: result })
    upstream_cfn_duration_seconds.observe(duration, labels: { result: result })
  end

  def export_text
    http_requests_total
    http_request_duration_seconds
    upstream_cfn_requests_total
    upstream_cfn_duration_seconds
    Prometheus::Client::Formats::Text.marshal(registry)
  end
end
