require "rails_helper"

RSpec.describe "POST /api/v1/generate", type: :request do
  it "VPCあり推奨構成（EC2 Public + RDS Private）でガードレールに合格し、CFn YAMLを返すこと" do
    payload = {
      architecture: {
        name: "SafeWeb3Tier",
        canvas_data: {
          vpc: { enabled: true, cidr: "10.0.0.0/16" },
          resources: [
            { id: "WebEC2", type: "ec2", subnet: "public" },
            { id: "PrimaryRDS", type: "rds", subnet: "private" }
          ]
        }
      }
    }

    post "/api/v1/generate", params: payload, as: :json

    expect(response).to have_http_status(:ok)
    body = JSON.parse(response.body)
    expect(body.dig("guardrails", "passed")).to be(true)
    expect(body.dig("guardrails", "warnings")).to be_empty
    expect(body["cfn_yaml"]).to include("Type: AWS::EC2::VPC")
    expect(body["cfn_yaml"]).to include("Type: AWS::RDS::DBInstance")
  end

  it "VPCレス構成（SNS + SQS ファンアウト）ではVPCを出力せず、Subscriptionを結線すること" do
    payload = {
      architecture: {
        name: "OrderFanout",
        canvas_data: {
          vpc: { enabled: false },
          resources: [
            { id: "OrderTopic", type: "sns" },
            { id: "BillingQueue", type: "sqs", subscribe_to: "OrderTopic" }
          ]
        }
      }
    }

    post "/api/v1/generate", params: payload, as: :json

    expect(response).to have_http_status(:ok)
    body = JSON.parse(response.body)
    expect(body["cfn_yaml"]).not_to include("AWS::EC2::VPC")
    expect(body["cfn_yaml"]).to include("Type: AWS::SNS::Topic")
    expect(body["cfn_yaml"]).to include("Type: AWS::SQS::Queue")
    expect(body["cfn_yaml"]).to include("Type: AWS::SNS::Subscription")
  end

  it "RDSがPublic Subnetに配置されている場合、ガードレール警告を返すこと" do
    payload = {
      architecture: {
        name: "RiskyRDS",
        canvas_data: {
          vpc: { enabled: true },
          resources: [
            { id: "ExposedRDS", type: "rds", subnet: "public" }
          ]
        }
      }
    }

    post "/api/v1/generate", params: payload, as: :json

    expect(response).to have_http_status(:ok)
    body = JSON.parse(response.body)
    expect(body.dig("guardrails", "passed")).to be(false)
    expect(body.dig("guardrails", "warnings").first).to include("Public Subnet")
  end
end
