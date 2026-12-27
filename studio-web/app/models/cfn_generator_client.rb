require "net/http"
require "json"
require "uri"

# 隣のコンテナ（cfn-generator）のAPIをHTTP経由で呼び出すクライアントクラス
class CfnGeneratorClient
  class ApiError < StandardError; end

  def self.generate(name:, description:, canvas_data:)
    base_url = ENV.fetch("CFN_GENERATOR_URL", "http://cfn-generator:3001")
    uri = URI.join(base_url, "/api/v1/generate")

    http = Net::HTTP.new(uri.host, uri.port)
    http.open_timeout = 3
    http.read_timeout = 5

    request = Net::HTTP::Post.new(uri.path, { "Content-Type" => "application/json" })
    request.body = JSON.generate({
      architecture: {
        name: name,
        description: description,
        canvas_data: canvas_data
      }
    })

    response = http.request(request)
    unless response.is_a?(Net::HTTPSuccess)
      raise ApiError, "cfn-generator returned HTTP #{response.code}"
    end

    JSON.parse(response.body).with_indifferent_access
  rescue StandardError => e
    raise ApiError, "cfn-generator との通信に失敗しました: #{e.message}"
  end
end
