require "net/http"
require "json"
require "uri"

# 隣のコンテナ（cfn-generator）のAPIをHTTP経由で呼び出すクライアントクラス
# - Current.request_id を X-Request-Id ヘッダで伝播し、2コンテナ間のログを1つのIDで紐づける
# - 通信時間と成功/失敗を Prometheus メトリクス（AppMetrics）に記録する
class CfnGeneratorClient
  class ApiError < StandardError; end

  def self.generate(name:, description:, canvas_data:, request_id: Current.request_id)
    base_url = ENV.fetch("CFN_GENERATOR_URL", "http://cfn-generator:3001")
    uri = URI.join(base_url, "/api/v1/generate")

    http = Net::HTTP.new(uri.host, uri.port)
    http.open_timeout = 3
    http.read_timeout = 5

    headers = { "Content-Type" => "application/json" }
    headers["X-Request-Id"] = request_id if request_id.present?

    request = Net::HTTP::Post.new(uri.path, headers)
    request.body = JSON.generate({
      architecture: {
        name: name,
        description: description,
        canvas_data: canvas_data
      }
    })

    start_time = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result_label = "error"

    begin
      response = http.request(request)
      unless response.is_a?(Net::HTTPSuccess)
        raise ApiError, "cfn-generator returned HTTP #{response.code}"
      end

      parsed = JSON.parse(response.body).with_indifferent_access
      result_label = "success"
      parsed
    rescue StandardError => e
      raise ApiError, "cfn-generator との通信に失敗しました: #{e.message}"
    ensure
      duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start_time
      AppMetrics.record_upstream_call(result: result_label, duration: duration)
    end
  end
end
