require_relative "app_metrics"

# 全HTTPリクエストの回数・ステータスコード・処理時間（REDメトリクス）を自動計測する Rack ミドルウェア
class PrometheusMetricsMiddleware
  EXCLUDED_PATHS = [ "/up", "/metrics" ].freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    raw_path = env["PATH_INFO"].to_s
    return @app.call(env) if skip_recording?(raw_path)

    start_time = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    status = 500
    begin
      status, headers, body = @app.call(env)
      [ status, headers, body ]
    ensure
      duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start_time
      AppMetrics.record_http_request(
        method: env["REQUEST_METHOD"].to_s,
        path: normalize_path(raw_path),
        status: status,
        duration: duration
      )
    end
  end

  private

  def skip_recording?(path)
    EXCLUDED_PATHS.include?(path) || path.start_with?("/assets/")
  end

  # /architectures/42 のような動的IDによるラベル爆発（高カーディナリティ問題）を防ぐ正規化
  def normalize_path(path)
    normalized = path.gsub(%r{/\d+(?=/|\z)}, "/:id")
    normalized.empty? ? "/" : normalized
  end
end
