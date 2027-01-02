require "rails_helper"
require_relative "../../lib/json_log_formatter"

RSpec.describe "CfnGenerator Observability & Chaos Injection", type: :request do
  after do
    ChaosInjector.reset!
  end

  describe "GET /metrics" do
    it "CFn生成リクエスト後にPrometheus形式のメトリクスを出力すること" do
      payload = {
        architecture: {
          name: "MetricsCheck",
          canvas_data: {
            vpc: { enabled: false },
            resources: [ { id: "OrderTopic", type: "sns" } ]
          }
        }
      }

      post "/api/v1/generate",
           params: payload,
           headers: { "X-Request-Id" => "shared-req-id-001" },
           as: :json

      expect(response).to have_http_status(:ok)
      expect(response.headers["X-Request-Id"]).to eq("shared-req-id-001")

      get "/metrics"
      expect(response).to have_http_status(:ok)
      expect(response.content_type).to include("text/plain; version=0.0.4")
      expect(response.body).to include("http_requests_total")
      expect(response.body).to include('service="cfn-generator"')
      expect(response.body).to include('cfn_templates_generated_total{guardrail_passed="true"}')
    end
  end

  describe "ChaosInjector (/api/v1/chaos & fault injection)" do
    it "CHAOS_ENABLED が無効な場合は設定変更APIを 403 Forbidden で拒否すること" do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("CHAOS_ENABLED").and_return("false")

      post "/api/v1/chaos", params: { error_rate: 100 }, as: :json
      expect(response).to have_http_status(:forbidden)
    end

    it "CHAOS_ENABLED=true のときエラー率100%を注入でき、共通 request_id 付きで HTTP 500 とメトリクスを記録すること" do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("CHAOS_ENABLED").and_return("true")

      post "/api/v1/chaos", params: { delay_ms: 10, error_rate: 100 }, as: :json
      expect(response).to have_http_status(:ok)
      chaos_body = JSON.parse(response.body)
      expect(chaos_body["delay_ms"]).to eq(10)
      expect(chaos_body["error_rate"]).to eq(100)

      post "/api/v1/generate",
           params: { architecture: { name: "ChaosTarget", canvas_data: { resources: [] } } },
           headers: { "X-Request-Id" => "chaos-trace-500" },
           as: :json

      expect(response).to have_http_status(:internal_server_error)
      error_body = JSON.parse(response.body)
      expect(error_body["request_id"]).to eq("chaos-trace-500")
      expect(error_body["error"]).to include("Simulated internal template engine failure")

      get "/metrics"
      expect(response.body).to include('cfn_fault_injections_total{fault_type="delay"}')
      expect(response.body).to include('cfn_fault_injections_total{fault_type="error"}')
      expect(response.body).to include('status="500"')
    end
  end

  describe "JsonLogFormatter" do
    it "一般ログも cfn-generator のサービス名と request_id を含む1行JSONに整形すること" do
      formatter = JsonLogFormatter.new(service_name: "cfn-generator")
      Current.request_id = "cfn-req-777"

      line = formatter.call("WARN", Time.utc(2027, 1, 3, 0, 0, 0), nil, "Chaos enabled")
      parsed = JSON.parse(line)
      expect(parsed["service"]).to eq("cfn-generator")
      expect(parsed["level"]).to eq("WARN")
      expect(parsed["request_id"]).to eq("cfn-req-777")
      expect(parsed["message"]).to eq("Chaos enabled")
    ensure
      Current.reset
    end
  end
end
