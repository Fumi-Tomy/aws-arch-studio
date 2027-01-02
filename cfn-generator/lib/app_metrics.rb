require "prometheus/client"
require "prometheus/client/formats/text"

# cfn-generator の Prometheus メトリクス定義・記録用モジュール
# - RED メトリクス（リクエスト数・HTTPステータス別エラー数・応答時間ヒストグラム）
# - 業務・カオス実験メトリクス（CFn生成数・ガードレール合否・疑似障害注入回数）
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

  def templates_generated_total
    @templates_generated_total ||= registry.counter(
      :cfn_templates_generated_total,
      docstring: "Total number of CloudFormation templates generated",
      labels: [ :guardrail_passed ]
    )
  end

  def fault_injections_total
    @fault_injections_total ||= registry.counter(
      :cfn_fault_injections_total,
      docstring: "Total number of simulated faults injected for Chaos Engineering drills",
      labels: [ :fault_type ]
    )
  end

  def record_http_request(method:, path:, status:, duration:)
    http_requests_total.increment(
      labels: { service: "cfn-generator", method: method, path: path, status: status.to_s }
    )
    http_request_duration_seconds.observe(
      duration,
      labels: { service: "cfn-generator", method: method, path: path }
    )
  end

  def record_template_generation(guardrail_passed:)
    templates_generated_total.increment(labels: { guardrail_passed: guardrail_passed.to_s })
  end

  def record_fault_injection(fault_type:)
    fault_injections_total.increment(labels: { fault_type: fault_type.to_s })
  end

  def export_text
    http_requests_total
    http_request_duration_seconds
    templates_generated_total
    fault_injections_total
    Prometheus::Client::Formats::Text.marshal(registry)
  end
end
