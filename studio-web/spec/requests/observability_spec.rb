require "rails_helper"
require_relative "../../lib/json_log_formatter"

RSpec.describe "StudioWeb Observability", type: :request do
  describe "GET /metrics" do
    it "Prometheus形式のREDメトリクスと上流API呼び出しメトリクスを返すこと" do
      get root_path
      expect(response).to have_http_status(:ok)

      get "/metrics"
      expect(response).to have_http_status(:ok)
      expect(response.content_type).to include("text/plain; version=0.0.4")
      expect(response.body).to include("http_requests_total")
      expect(response.body).to include('service="studio-web"')
      expect(response.body).to include("http_request_duration_seconds_bucket")
      expect(response.body).to include("studio_upstream_cfn_requests_total")
    end

    it "動的IDを含むパスを /:id に正規化してラベル爆発を防ぐこと" do
      arch = Architecture.create!(
        name: "MetricsTarget",
        canvas_data: { vpc: { enabled: false }, resources: [] },
        cfn_yaml: "Resources: {}",
        guardrail_passed: true
      )

      delete architecture_path(arch)
      expect(response).to have_http_status(:see_other)

      get "/metrics"
      expect(response.body).to include('path="/architectures/:id"')
      expect(response.body).not_to include("path=\"/architectures/#{arch.id}\"")
    end
  end

  describe "X-Request-Id propagation in CfnGeneratorClient" do
    it "上流の cfn-generator 呼び出し時に X-Request-Id ヘッダを引き継ぎ、成功メトリクスを記録すること" do
      fake_http = instance_double(Net::HTTP)
      allow(Net::HTTP).to receive(:new).and_return(fake_http)
      allow(fake_http).to receive(:open_timeout=)
      allow(fake_http).to receive(:read_timeout=)

      captured_request = nil
      fake_response = Net::HTTPOK.new("1.1", "200", "OK")
      allow(fake_response).to receive(:body).and_return(
        JSON.generate({ cfn_yaml: "Resources: {}", guardrails: { passed: true, warnings: [] } })
      )
      allow(fake_http).to receive(:request) do |req|
        captured_request = req
        fake_response
      end

      CfnGeneratorClient.generate(
        name: "TraceTest",
        description: "desc",
        canvas_data: {},
        request_id: "req-trace-abc-123"
      )

      expect(captured_request["X-Request-Id"]).to eq("req-trace-abc-123")

      get "/metrics"
      expect(response.body).to include('studio_upstream_cfn_requests_total{result="success"}')
    end

    it "上流が HTTP 500 を返した際に ApiError を送出し、エラーステータスのメトリクスを記録すること" do
      fake_http = instance_double(Net::HTTP)
      allow(Net::HTTP).to receive(:new).and_return(fake_http)
      allow(fake_http).to receive(:open_timeout=)
      allow(fake_http).to receive(:read_timeout=)

      fake_error_response = Net::HTTPInternalServerError.new("1.1", "500", "Internal Server Error")
      allow(fake_error_response).to receive(:body).and_return('{"error":"simulated"}')
      allow(fake_http).to receive(:request).and_return(fake_error_response)

      expect {
        CfnGeneratorClient.generate(
          name: "FailTest",
          description: "desc",
          canvas_data: {},
          request_id: "req-trace-err-500"
        )
      }.to raise_error(CfnGeneratorClient::ApiError, /HTTP 500/)

      get "/metrics"
      expect(response.body).to include('studio_upstream_cfn_requests_total{result="error"}')
    end
  end

  describe "JsonLogFormatter" do
    it "LogrageのJSON文字列はそのまま出力し、一般ログはrequest_id付きの純粋な1行JSONに変換すること" do
      formatter = JsonLogFormatter.new(service_name: "studio-web")
      Current.request_id = "req-json-999"

      raw_json = '{"method":"GET","path":"/","status":200,"service":"studio-web"}'
      expect(formatter.call("INFO", Time.utc(2027, 1, 3, 0, 0, 0), nil, raw_json)).to eq("#{raw_json}\n")

      wrapped = formatter.call("ERROR", Time.utc(2027, 1, 3, 0, 0, 0), nil, "Upstream timeout")
      parsed = JSON.parse(wrapped)
      expect(parsed["service"]).to eq("studio-web")
      expect(parsed["level"]).to eq("ERROR")
      expect(parsed["request_id"]).to eq("req-json-999")
      expect(parsed["message"]).to eq("Upstream timeout")
    ensure
      Current.reset
    end
  end
end
